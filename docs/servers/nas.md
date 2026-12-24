# NAS: from TrueNAS SCALE to NixOS

A separate item of the [servers plan](README.md): replacing TrueNAS SCALE on `nas` with NixOS from
this flake. It is planned apart from the other hosts because the NAS holds the data (two ZFS pools),
the S3 service the backups and caches use, and the OpenBao every other machine reads its secrets
from. Keep the status below true.

Last updated: 2026-12-24.

## What the NAS does today

Read from home-ops on 2026-12-21: `docker/nas/README.md`, `docs/backups/README.md`,
`docs/nas/drive-inventory.md` and the cluster manifests. What only TrueNAS knows is under "Inventory from TrueNAS".

- **Hardware:** Supermicro SC846, 24 front bays. `10.1.20.12`, VLAN 20.
- **Pools:**
  - `tank`: 2x 12-wide raidz2, all 24 front bays. Media and documents; NFS to the cluster.
  - `drone`: 4x Intel SSD raidz1 on an internal enclosure. Holds Garage's metadata (`/mnt/drone/garage/meta`).
  - `boot-pool`: one NVMe, TrueNAS's own. Replaced by the NixOS install.
- **NFS** to the cluster: `/mnt/tank/media` (ten mounts) and `/mnt/tank/apps/paperless`, server
  `nas.internal.greyrock.io`.
- **S3** (`s3.greyrock.io`): Garage, in Docker behind Traefik. TrueNAS's built-in S3 service (unit `truenas_s3`, binary `s3d`,
  `10.1.20.12:9000`) still runs, without a bucket, a key or a route. Buckets and users:
  - `kopiur`: cluster app backups (kopiur), mirrored to R2. On Garage since 2026-12-23.
  - `cnpg`: CloudNativePG backups, mirrored to R2 by `offsite-sync`. On Garage since 2026-12-23.
  - `niks3-cache`: this flake's binary cache; not mirrored, rebuildable. On Garage since 2026-12-23.
  - `claude-sync`: the desktops' Claude settings sync. On Garage since 2026-12-23.
  - `restic-todds-desktop`, `restic-todds-workstation`: each desktop's `/home` backup
    ([backup](../backup.md)). On Garage since 2026-12-23.
- **doco-cd stacks** (`docker/nas/`):
  - `00-frr`: BGP announcement of `10.1.25.21/32` (Traefik's address) to `office-gw` and `office-crs309`.
  - `01-dexd`: Docker labels to Technitium records.
  - `02-traefik`: reverse proxy for `*.greyrock.io` on this host, including TrueNAS-run services.
  - `03-exporters`: node-exporter and smartctl-exporter.
  - `05-coolercontrol`: fan control.
  - `06-zot`: the container registry `registry.greyrock.io`.
  - `04-garage`: Garage, the S3 service that replaces TrueNAS's ("S3" below); all six buckets are on it.
  - `07-openbao`: OpenBao `bao.greyrock.io`, unsealed through dns-01's unlocker (transit seal), with a
    nightly snapshot to R2.
- **Configured in the TrueNAS UI, not in any repository:** everything under "Inventory from TrueNAS".

## Inventory from TrueNAS

Read on the NAS on 2026-12-23 with read-only `midclt call`, `zfs`, `zpool` and `exportfs` commands; credentials were
never printed. The method names were checked against the middleware source (tag `TS-27.0.1`; the NAS runs
27.0.0-RC.1).

### Pools and datasets

`tank` and `drone` are `ONLINE` without errors; `ashift` 12, `autotrim` on, `failmode` continue. No dataset is
encrypted, deduplicated or a volume, and none has a quota except TrueNAS's own `drone/.system/cores`. Both pools set
`compression=lz4`, `atime=off`, `xattr=sa`, `acltype=posix`, `aclmode=discard` and `aclinherit=discard` at the root, and
the datasets inherit them unless the table says otherwise. The properties live in the pool, so NixOS gets them with the
import and sets none.

| Dataset | Used | Differs from the pool | On NixOS |
|---|---|---|---|
| `tank/media` | 61.2T | `recordsize=1M` | stays, NFS export |
| `tank/apps` | 152G | | stays: `paperless` (NFS export), `zot`, `openbao`, `coolercontrol`, `node-exporter`, each a directory |
| `tank/s3/*` | 187G (destroyed 2026-12-23) | `acltype=nfsv4`, `aclmode=restricted`, `aclinherit=passthrough` | gone |
| `drone/s3/*` | 73.5G (destroyed 2026-12-23) | the same as `tank/s3/*` | gone |
| `drone/garage/meta`, `tank/garage/data` | created after the inventory | `recordsize` 16K and 1M | stays: Garage's metadata and data |
| `tank/iso` | 2.18G | | one Fedora IoT image; destroyed at the install (owner, 2026-12-24), not mounted |
| `tank/homedirs` | 393K | | effectively empty (`todd`, 9 entries); destroyed at the install (owner, 2026-12-24), not mounted |
| `drone/ix-apps` | 3.10G | mounted at `/mnt/.ix-apps` | goes: Docker's data and TrueNAS's app catalogue |
| `drone/.system` | 2.67G | `mountpoint=legacy` | goes: TrueNAS's logs, configuration backups and netdata |

- Mountpoints are `/mnt/<dataset>` because TrueNAS imports pools with `altroot=/mnt` (`plugins/pool_/import_pool.py`); none is
  set on `tank` or `drone` themselves. Imported without it they mount at `/tank` and `/drone`, so the host configuration has to
  bring `/mnt` back: the NFS paths and the containers' directories depend on it.
- `acltype=nfsv4` is a TrueNAS addition: on Linux, OpenZFS treats it as `off` (`zfsprops(7)`). Only the `s3` datasets use it.
- `networking.hostId` is `4baf7f2e`, the NAS's present one (`hostid`): with the same id the pools import without force.
- Docker's named volumes are in `drone/ix-apps`: among them Traefik's `acme` (the wildcard certificate). It is not carried
  over: Caddy cannot read `acme.json` and gets its own certificate.
- `/home/truenas_admin` (OpenBao's seal token and CA, doco-cd's credentials) is not on `tank` or `drone`, so the install
  on the boot NVMe wipes it: OpenBao's seal files have to be put on the NixOS host another way before it can unseal.

### NFS exports

| Path | Clients | Every client becomes | Cluster |
|---|---|---|---|
| `/mnt/tank/media` | any host | `media:media`, 2000:2000 | ten mounts; every one of those apps runs as 2000:2000 |
| `/mnt/tank/apps/paperless` | any host | `k8s:users`, 1000:100 | paperless |

Options from `exportfs -v`: both `rw,sync,wdelay,hide,secure,root_squash,all_squash,sec=sys` with `anonuid` and `anongid` as
above; `no_subtree_check` on `media` only, because `paperless` is a directory inside `tank/apps`, not a dataset. NFSv3 and
NFSv4, 12 threads, no Kerberos, no RDMA. The directories are owned by the same ids with mode `2775` and have no extended
ACL. On NixOS: `services.nfs.server.exports` with the same paths, `all_squash` and numeric ids (paperless's become 2001:2001, "Users and groups"), limited to the cluster's
nodes, which TrueNAS does not do today.

### Users and groups

| User | uid:gid | For | On NixOS |
|---|---|---|---|
| `media` | 2000:2000 | the media export | stays, same ids |
| `k8s` | 1000:100 (`users`) | the paperless export; a group `k8s` (1000) exists and has no member | goes, replaced by `paperless`, 2001:2001 (owner, 2026-12-23), so that `todd` is 1000 here as on every other host. At the install: `anonuid=2001,anongid=2001` on the export, `chown -R 2001:2001 /mnt/tank/apps/paperless` (the owner says it is empty; look first), and `USERMAP_UID` and `USERMAP_GID` `"2001"` in home-ops `kubernetes/apps/selfhosted/paperless`, which sets only `USERMAP_GID: "100"` today. No other cluster app uses 1000 on the NAS |
| `kopiur`, `cnpg`, `claude-sync`, `niks3-cache`, `restic-todds-desktop`, `restic-todds-workstation` | 3002, 3003, 3009, 3000, 3004, 3005 (gid the same) | nothing any more: each owned the S3 bucket of the same name | go at the install |
| `kanidm` | 3001:3001 | nothing: it has no bucket and no key any more | goes |
| `truenas_admin` | 950:950 | administration, passwordless sudo | goes |

None of them except `truenas_admin` can log in. The container data in `tank/apps` has its own ids: `zot` 1000:1000 (would be `todd`'s uid: zot gets its own user, 2002:2002, at the install, and its data is `chown`ed; [zot](#zot)), and
OpenBao's from its image (100:1000, home-ops `docker/nas/README.md`).

### Tasks

| Task | Today | On NixOS |
|---|---|---|
| Snapshots | **none**; the only snapshots are six TrueNAS made of `drone/ix-apps` before its updates | sanoid is new, not a copy; what it keeps: [Decisions](#decisions) |
| Replication, cloud sync, cloud backup, rsync | none | none; `services.syncoid` is not needed |
| Scrub | `tank` and `drone` on the 1st of each month at 00:00, threshold 35 days | `services.zfs.autoScrub`, monthly |
| SMART tests | none; `smartd` is not running. TrueNAS removed them from its UI in 25.10 and would have turned existing ones into cron jobs, and there is none | `services.smartd` with a self-test schedule is new; the smartctl exporter and its alerts stay |
| Cron jobs | none | |
| Init script | `sleep 30 && systemctl restart truenas-discoveryd` after boot | goes |

**No scrub was on record for either pool** when the inventory was read: `zpool status` printed no `scan:` line, which it does whenever a scrub or a
finished resilver is recorded. The schedule is on, but TrueNAS skips a run when the pool's history has a `zpool create`,
`import` or `scrub` in the last 34 days (`plugins/zpool/scrub_impl.py`), and every boot imports the pools. The last boot was
2026-11-23 (Prometheus, `node_boot_time_seconds`), so nothing had scrubbed them. The owner started a scrub of both by hand on
2026-12-23, and by the same rule the scheduled run on 2027-01-01 is skipped. Both pools need a finished scrub without errors
before the install.

### S3

As inventoried, before the move to Garage: TrueNAS listens on `10.1.20.12:9000` without TLS and has no region set. Six buckets, all enabled, each owned by the user of the same
name; **no grants or policies**, no versioning, no object lock, no audit. Buckets created over S3 would go to `drone/s3`,
but no key could create any. It had seven access keys, one per bucket and two for `claude-sync`; all were deleted on 2026-12-23
("Status", "Cleaned up"), and the owner deleted the buckets and their datasets the same day. The consumers' keys are Garage's ("Garage's setup").

On Garage: each key gets read and write on its own bucket and nothing else. Only `niks3` is also the owner of its bucket, because Garage lets
nobody else read or set lifecycle rules ("Garage's setup").

### Alerts and the rest

- **Alerts:** two services, `SNMP Trap` and `E-Mail`, both for `WARNING` and above; no mail server is set, so the
  e-mails cannot be sent. No alert class is changed. The alerts that work are Prometheus's (`ZfsUnexpectedPoolState`, the smartctl
  rules, `OpenBao*`), which stay. A finished scrub with errors and an overdue scrub have none, so NixOS needs one.
- **Services on:** NFS, SSH, S3 and SMB. SMB has no share and goes. No iSCSI target, app, VM, container, tunable or
  reporting exporter; no UPS (its service is off).
- **Containers:** the eleven that home-ops described on that day, all running, and no other; `garage` came after it.
- **Network:** one interface in use, `enp36s0f0`, MTU 9000 (`mySystem.network.static.mtu` on NixOS), static `10.1.20.12/24` and `10.1.25.21/32` (the address FRR
  announces), IPv6 by router advertisement, gateway `10.1.20.1`, DNS `10.1.20.23` and `10.1.20.25`, NTP
  `time1` to `time4.internal.greyrock.io`.

## Replacements

Checked 2026-12-21 against this flake's locked nixpkgs.

| Today | NixOS | Notes |
|---|---|---|
| ZFS pools `tank`, `drone` | `boot.supportedFilesystems = [ "zfs" ]`, `boot.zfs.extraPools`, `networking.hostId` | imported as they are; no `zpool upgrade` until the move is settled, so TrueNAS can still import them |
| Snapshots: none today | `services.sanoid` | new; retention under [Decisions](#decisions) |
| Scrubs; no SMART tests today | `services.zfs.autoScrub`, `services.smartd` | self-tests are new |
| NFS exports | `services.nfs.server` (`nixos/modules/nas/nfs.nix`) | same paths and ids ("NFS exports"), NFSv4 only, for the cluster nodes only |
| S3 service | `services.garage`, with garage-ui | Garage replaces it on TrueNAS first, in Docker; NixOS takes over its data. See "S3" below |
| FRR | `services.frr` | same BGP session and announcement |
| Traefik | `mySystem.internalCaddy` (`nixos/modules/internal-caddy.nix`), one entry in `sites` per name | Caddy, not Traefik (owner, 2026-12-23), as on the resolvers and dns hosts. It serves `s3.greyrock.io` (Garage), `garage.greyrock.io` (garage-ui), `bao.greyrock.io` and `registry.greyrock.io` on `10.1.25.21`, with a Cloudflare token of its own |
| dexd | not run | its names become a DNSEndpoint in home-ops, as the resolvers' did ([servers](README.md#decisions)) |
| node-exporter, smartctl-exporter | `services.prometheus.exporters.node`, `.smartctl` | node-exporter's ZFS collector has the pools' state; the last scrub's end and errors are a textfile metric (`nixos/modules/nas/zfs.nix`) |
| CoolerControl | `programs.coolercontrol` (`nixos/modules/coolercontrol.nix`, trait `coolercontrol`) | settings per host in `mySystem.coolercontrol.settingsDir`; the NAS leaves `it87.enable` off, its fans are on the BMC: the container uses `ipmitool` and the script `fan` through a plugin (home-ops `docker/nas/05-coolercontrol`), which `nixos/modules/nas/fans.nix` (trait `bmcFans`) brings; the plugin is `pkgs/coolercontrol-custom-device` |
| zot | `pkgs/zot` with a systemd unit of its own | not in nixpkgs, no NixOS module; same data, own user. See "zot" below |
| OpenBao | `services.openbao` | same Raft data and transit seal config; nightly R2 snapshot as a systemd timer |
| doco-cd | not needed | comin deploys |

### S3

TrueNAS's S3 service (`s3d`) is replaced by **Garage** (owner's choice, 2026-12-21), managed through
**[garage-ui](https://github.com/noooste/garage-ui)**. MinIO is ruled out.

**The move to Garage happens on TrueNAS, before NixOS** (owner, 2026-12-23): Garage runs in Docker beside
`s3d`, the consumers move to it one at a time, and the NixOS install later starts `services.garage` on the same
metadata and data. The install day then has no bucket copy and no new S3 keys, each consumer can be checked while
the old service is still there, and a rollback to TrueNAS (its configuration restored) runs the same Garage on the
same data.

Garage ran on this NAS in Docker before, with kopiur and CloudNativePG on it, until home-ops #802 and #804
(2026-11-16) moved S3 to TrueNAS because that is built in, not because of a fault in Garage (owner, 2026-12-23).
The old stack is in home-ops' history: `git show b32f7827^:docker/codswallop/04-garage/docker-compose.yaml` and
`config/garage.toml` beside it. #804 says its data stayed in `/mnt/tank/apps/garage/data` and
`/mnt/drone/apps/garage/meta`; both are gone (2026-12-23). The new Garage starts empty.

#### Garage's setup

One node, replication factor 1. Chosen so that NixOS can take it over unchanged. It runs as home-ops `docker/nas/04-garage`;
how to operate it is in home-ops `docker/nas/README.md`, "Garage":

- **Version:** the container's tag is never newer than `garage_2` in this flake's locked `nixpkgs-stable` (the servers' release), and Renovate does
  not raise it past that before the install, so that NixOS never starts an older Garage on newer data. The cap is
  home-ops `.renovate/apps/garage.json5`, raised by hand after `nixpkgs-stable` has the newer version.
- **Datasets:** metadata on the SSD pool (`drone/garage/meta`), data on `tank` (`tank/garage/data`), where the largest
  buckets already live; Garage places data per node, not per bucket. The owner created them, `recordsize` 16K and 1M,
  owned by `3006:3006` with mode `0700`.
- **User:** a fixed UID and GID, which the NixOS host gives its `garage` user too. The old stack's
  `3000:4000` cannot be used again: uid 3000 is `niks3-cache` now. `3006:3006` is free (no user or group above has it).
- **Metadata engine:** `db_engine = "sqlite"`, not the old stack's LMDB. Garage's documentation says LMDB is prone to
  corruption after an unclean shutdown, and that such a database is generally not recoverable; with one node there is
  no replica to rebuild it from
  ([configuration](https://garagehq.deuxfleurs.fr/documentation/reference-manual/configuration/),
  [known issues](https://garagehq.deuxfleurs.fr/documentation/reference-manual/known-issues/)).
- **Metadata snapshots:** `metadata_auto_snapshot_interval` is set. The same known-issues page says a filesystem
  snapshot of the metadata directory may be inconsistent, so the ZFS snapshots are not the only copy. It is `6h`, in
  `snapshots/` in the metadata directory; the first automatic one is from 2026-12-23 18:30:11, 3 hours after
  the last start (15:30:11): `snapshots/2026-12-23T23:30:11Z/db.sqlite`, 347 MB (`ls -lR` on the NAS). Garage makes it 3 hours after a start, half the interval, and then every 6 to 7.2 hours
  (`src/model/snapshot.rs`), and every restart of the container starts that again.
- **Durability:** `metadata_fsync` and `data_fsync` are on, because there is no replica; NixOS keeps both.
- **Layout:** the container starts with `--single-node`, which wrote layout version 1 on the first start. NixOS needs no flag:
  the layout is in the metadata.
- **Region:** `us-east-1`, path-style requests; a request signed for another region is refused.
- **Names** (owner, 2026-12-23): `s3.greyrock.io` stays the S3 name for good and ends up answered by Garage;
  `garage.greyrock.io` becomes garage-ui at the move to NixOS. Until then `garage.greyrock.io` is Garage's S3 API, used only
  to copy and check, and no consumer is configured with it.
- **Routing:** the router `garage-s3` on the `garage` container (home-ops `docker/nas/04-garage`) sends all of `s3.greyrock.io` to Garage, and dexd writes
  the name's record from it; on NixOS Caddy takes over. While the buckets moved, it had one path pair per moved bucket
  (``Path(`/<b>`) || PathPrefix(`/<b>/`)``) with a priority above Traefik's `truenas-s3` router, which sent the rest to `s3d`. After a merge restart
  doco-cd; a restart within a few seconds of the merge still reads the old commit, so check the label on the container. Restart it a second time only
  when `docker ps` shows no container being replaced: on 2026-12-23 a second restart interrupted the replacement, and Garage ran as
  `<id>_garage` until `docker rename` gave it its name back.
- **Lifecycle rules:** Garage has them, `s3d` did not. niks3 installs one at its start that aborts incomplete uploads under `nar/` after 2 days;
  home-ops had turned that off for `s3d` (`--abort-incomplete-uploads-days=0`). A key needs `--owner` for it: with read and write alone niks3 logs
  a warning (tested).
- **Keys:** one per consumer, each at its own new OpenBao path, recorded as the owner's rules say. `offsite-sync`
  shared CloudNativePG's key on `s3d`; on Garage it has its own, read-only.
  Fields `access_key_id` and `secret_access_key`. Issuer of all: Garage on `nas`, revoked with
  `sudo docker exec garage /garage key delete --yes <name>`. The cluster's keys and Garage's RPC secret are recorded in
  home-ops `docker/nas/README.md`; the desktops' are:

  | Name in Garage | Stored at | Used by | Grant when it moves |
  |---|---|---|---|
  | `claude-sync-todds-desktop` | `kv/workstation/garage-s3-claude-sync-todds-desktop` | claude-sync on `todds-desktop` | read, write on `claude-sync` |
  | `claude-sync-todds-workstation` | `kv/workstation/garage-s3-claude-sync-todds-workstation` | claude-sync on `todds-workstation` | read, write on `claude-sync` |
  | `restic-andys-desktop` | `kv/workstation/garage-s3-restic-andys-desktop` | restic on `andys-desktop` | read, write on `restic-andys-desktop` (made on Garage, nothing to move) |
  | `restic-todds-desktop` | `kv/workstation/garage-s3-restic-todds-desktop` | restic on `todds-desktop` | read, write on `restic-todds-desktop` |
  | `restic-todds-workstation` | `kv/workstation/garage-s3-restic-todds-workstation` | restic on `todds-workstation` | read, write on `restic-todds-workstation` |

- **garage-ui** was not needed for the move; it comes with NixOS, at `garage.greyrock.io` ("garage-ui" below).

Garage has no conditional writes (`If-None-Match`) and no object
lock (its known-issues page): check whether a consumer needs either before it moves. claude-sync needs neither: its S3 client
(`internal/storage/s3/s3.go`) only puts, gets, deletes (also in batches), lists and heads. niks3 needs neither: it puts, gets, heads,
deletes (also in batches), presigns and makes multipart uploads, and its source expects Garage's answer to an abort. restic needs neither:
it puts, gets (also ranges), heads, lists and deletes single objects and asks for the bucket's location; it would make a multipart upload only
above 200 MiB (`internal/backend/s3/s3.go`), and its largest object in the two buckets is 24.3 MB. CloudNativePG's backup plugin
(`plugin-barman-cloud`, which runs Barman's `barman-cloud-*` commands) needs neither: Barman sends `If-None-Match` only from its own server's WAL
archiver (`wal_archiver.py`), and checks object lock only with an option the plugin does not set. It puts, gets, lists, deletes in batches and makes
multipart uploads; boto3 adds a CRC32 checksum as a trailer (`STREAMING-UNSIGNED-PAYLOAD-TRAILER`), which Garage accepts. kopiur reaches S3 only
through Kopia, which needs neither: `repo/blob/s3/s3_storage.go` puts with multipart off and a `Content-MD5` header, gets (also ranges), heads, lists and deletes single
objects, and uses object lock only when a retention is configured, which it is not.

A copy gives every object a new modification time. A consumer that compares it sees everything as new: claude-sync did, so each
desktop pushed before its first pull ([home](../migration/home.md#claude-sync)). niks3 does not: its garbage
collection goes by its database. restic does not either: its backend reads only names and sizes (`FileInfo`), and the age of a lock is in
the lock itself. Barman does not: retention goes by the times in `backup.info` and the WAL names. `offsite-sync` does not: it runs with `--size-only`.
Kopia compares it in two places, and neither loses data: its maintenance (`pack_gc.go`, `cleanup_logs.go`, `epoch_manager.go`) deletes only what is old
enough, so new times only delay a deletion, by a day for unreferenced packs and up to its 30 days for logs; and `kopia repository sync-to` copies every blob
that is newer at the source, so the first replication to R2 after a copy uploads the whole repository again.

A plain `rclone copy` drops the `Content-Encoding` header, and `rclone check` does not notice. niks3 needs it (its narinfos, listings and logs are
stored as zstd): copy with `--metadata` and compare the headers of both sides (`rclone lsjson -R --metadata`). `s3d` gives no checksums either, so
`rclone check` alone compares only sizes; `rclone check --download` compares the contents.

#### garage-ui

Packaged on 2026-12-24 (step 43) and in the host configuration (`nixos/modules/nas/garage-ui.nix`), not deployed: it runs once the NAS is on NixOS. `pkgs/garage-ui` builds a release with that release's own
`nix/package.nix` and the servers' nixpkgs. It is not a flake input, because Renovate does not move an input pinned to a tag
([dependencies](../dependencies.md#what-it-updates)). Read from its source at v0.15.1 and tested in local containers ("Status").

- **Garage:** it needs 2.1.0 or later (its README); the NAS runs 2.6.0. It needs Garage's admin API, which is off on the NAS today: NixOS sets
  `[admin] api_bind_addr = "127.0.0.1:3903"`, on localhost because `/metrics` there answers without a token. No `admin_token` in `garage.toml`: that one can do everything.
- **Login:** OIDC only, with `auth.admin` and `auth.token` off (their login routes then do not exist). Settings that worked with Pocket ID 3.4.0, the release
  home-ops runs: `issuer_url` `https://auth.greyrock.io`, scopes `openid email profile groups`, `role_attribute_path: groups`,
  `admin_role: garage-admins`, `username_attribute: preferred_username`, `email_attribute: email`, `name_attribute: name`, `cookie_secure: true`, and
  `server.root_url` `https://garage.greyrock.io`. Without `access_control` only members of the admin group get in; it refuses to start with OIDC and no admin role.
- **Pocket ID client:** confidential, `pkceEnabled` off (garage-ui sends no code challenge), callback `https://garage.greyrock.io/auth/oidc/callback`, logout callback
  `https://garage.greyrock.io/login`, `allowedUserGroups` `garage-admins`.
- **Admin token:** its own, limited to `GetClusterHealth,GetClusterStatus,GetClusterStatistics,GetNodeInfo,GetNodeStatistics,ListBuckets,GetBucketInfo,CreateBucket,UpdateBucket,DeleteBucket`.
  Left out on purpose: `GetKeyInfo`, which returns the secret of every key, and `CreateKey` and `AllowBucketKey`, which together open every bucket. So the
  page of access keys shows an error, and keys and their grants stay with the `garage` command. Garage refuses to delete a bucket that is not empty.
- **S3 key:** its own, read-only on every bucket: the browser lists and downloads, and a delete is refused. The buckets are mostly backups.
- **Endpoints:** `garage.endpoint` `127.0.0.1:3900` with `use_ssl` off, `admin_endpoint` `http://127.0.0.1:3903`, `region` `us-east-1`; `cors.enabled` off.
- **Never set `logging.level: debug`:** it logs the OIDC access token (`internal/routes/routes.go`).
- **Start order:** it exits when Garage's admin API or Pocket ID does not answer at its start. Pocket ID runs in the cluster, which needs the NAS, so the
  unit has to keep retrying (`RestartSec`, `StartLimitIntervalSec = 0`) and start after Garage. The release's NixOS module (`nix/module.nix`: a dynamic user, the settings as
  YAML, secrets as `GARAGE_UI_*` in an environment file, the session key kept in `/var/lib/garage-ui`) evaluates on `nixpkgs-stable`, but has only
  `Restart=on-failure`, which systemd's start limit can end.

Credentials to make before the install; none exists yet. Keys and tokens are in Garage's metadata, which NixOS takes over, so the first two can be
made while TrueNAS still runs:

| Name at the issuer | Issuer | Stored at | Used by |
|---|---|---|---|
| admin token `garage-ui` | Garage on `nas`; made with `garage admin-token create --scope <the list above> garage-ui`, revoked with `garage admin-token delete` | `kv/hosts/nas/garage-ui-admin-token#token` | garage-ui |
| S3 key `garage-ui` | Garage on `nas`; made with `garage key create garage-ui`, then `garage bucket allow --read --key garage-ui <bucket>` for each bucket | `kv/hosts/nas/garage-s3-garage-ui#access_key_id`, `#secret_access_key` | garage-ui |
| OIDC client `garage-ui` | Pocket ID; not made by hand: a `PocketIDOIDCClient` and a `PushSecret` in home-ops, as zot has | `kv/cluster-push/pocket-id-garage-ui#client_id`, `#client_secret` | garage-ui |

The owner also adds the group `garage-admins` with its members to `greyrock-labs/pocket-id-provision`, and home-ops' `scripts/openbao/nixos_hosts.yaml` lists the
`kv/cluster-push/` path for `nas`. The session key is not a stored credential: garage-ui makes it at its first start.

#### Moving the buckets

Sizes read on the NAS on 2026-12-23; one dataset per bucket:

| Bucket | Dataset | Size |
|---|---|---|
| `kopiur` | `drone/s3/kopiur` | 49.1G |
| `niks3-cache` | `drone/s3/niks3-cache` | 16.7G |
| `cnpg` | `drone/s3/cnpg` | 7.39G |
| `claude-sync` | `drone/s3/claude-sync` | 385M |
| `restic-todds-desktop` | `tank/s3/restic-todds-desktop` | 165G |
| `restic-todds-workstation` | `tank/s3/restic-todds-workstation` | 21.9G |

Before the move, the free space (`zfs list`, 2026-12-23): `tank` 171T, `drone` 1.96T, so a second copy of all 260G fits.

Both services run, so the data moves over S3 with rclone, from `s3d` to Garage. One bucket at a time, the least
critical first: `claude-sync`, `niks3-cache`, `restic-todds-workstation`, `restic-todds-desktop`, `cnpg`, `kopiur`.
For each, with the rclone remotes `s3d` = `http://10.1.20.12:9000` (`s3d` itself, whatever Traefik routes) and `garage` =
`https://garage.greyrock.io`:

**Run rclone on the NAS itself** (owner, 2026-12-23): both services are there, so a desktop only adds a round trip over the network. The buckets up to
`cnpg` were copied from `todds-desktop` (wired, 2.5 GbE), `kopiur` on the NAS: a throwaway container of `offsite-sync`'s rclone image on the `apps` network,
from `http://10.1.20.12:9000` to `http://garage:3900`, its keys in a root-only `--env-file` under `/run`. With `--transfers 64` that did about 140 MiB/s on Kopia's packs and 80 small
objects a second, and `rclone check --download` read both copies in 70 seconds. Keep `tank`'s scrub paused while buckets move (owner, 2026-12-23). Measured from the desktop with
`restic-todds-desktop` and `tank`'s scrub paused: 57, 78 and 106 MiB/s with `--transfers` 16, 32 and 64. The scrub cost about a fifth
at 32 (64 instead of 81 MiB/s); `sudo zpool scrub -p tank` pauses it and `sudo zpool scrub tank` resumes it. `rclone check --download`
reads both copies, at 280 MiB/s with `--checkers 48`. Small objects are slower: `cnpg`'s WAL files went at about 50 a second with the scrub running and 60 to 70
with it paused.

1. Check that the Garage bucket is empty (`rclone lsf garage:<b>` prints nothing) and that the consumer's key has no
   permission on it yet: only the key rclone copies with can write there until step 4. Then copy while the consumer
   keeps running: `rclone copy --metadata s3d:<b> garage:<b>`.
2. Stop the consumer; it stays stopped until it has its new key in step 4. For `cnpg` and `kopiur`, first suspend the R2 mirror as well (home-ops
   `docs/backups/restore-from-r2.md` has the commands): `offsite-sync` runs `rclone sync`, which deletes from R2
   what its source does not have, so it must never read a partly filled bucket.
3. Final pass, only while the consumer has never written to Garage: `rclone sync --metadata --dry-run s3d:<b> garage:<b>` first,
   whose deletions may only be objects the consumer deleted from `s3d` since step 1, then the same without `--dry-run`,
   then `rclone check --download s3d:<b> garage:<b>`: 0 differences. Once the consumer has written to Garage, `s3d` is the older
   copy and this direction is never synced again.
   For `cnpg` "stopped" meant held: the databases kept running while their Flux Kustomizations were suspended and their
   ExternalSecrets patched to the Garage key before it had any access. `s3d` does not know that key and Garage refused it, so nothing
   was written to either side; PostgreSQL kept the WAL in `pg_wal` and retried by itself after the switch. Barman's list and retention commands fail
   then too, so the plugin deletes no Backup object. For `kopiur` it meant `suspend: true` on `ClusterRepository/nas` (snapshots, retention, maintenance,
   verification, restores and replication wait; each schedule keeps one snapshot waiting and takes it afterwards) and on `RepositoryReplication/r2`, the Flux Kustomization
   `system/kopiur-repository` suspended so that nothing reverts them, and the Kopia server scaled to 0, which `suspend` does not stop. Jobs already running and Snapshot
   deletions go on under `suspend`: wait until there are none. Never give the key access to an empty or partial bucket: an empty list makes it delete them.
4. With the consumer still stopped (its old key is refused by Garage): give its new key access to the bucket (on the NAS, `sudo docker exec garage /garage bucket allow --read --write
   --key <name> <b>`, only `--read` for `offsite-sync-cnpg`), switch the bucket's path on
   `s3.greyrock.io` to Garage ("Routing"), give the consumer its new key, only then start it, and check that it reads and writes: a
   claude-sync pull and push; a Nix substitute from niks3 and an upload from CI; a restic backup and `restic check` from
   the desktop; a CloudNativePG backup, WAL archiving and `offsite-sync`; a kopiur snapshot, a restore and the
   replication to R2.
5. If it fails, stop the consumer again and bring what it wrote back before removing the bucket's path from
   Garage's router and giving it the old key again:
   `rclone copy --metadata garage:<b> s3d:<b>`, then `rclone check --one-way garage:<b> s3d:<b>`: 0 differences. Without that the old
   bucket lacks everything since step 3 (WAL and backups, snapshots, objects niks3's database already lists). `copy`, not
   `sync`, so nothing is deleted from the only other copy: objects the consumer deleted on Garage since then are back in
   the old bucket (`rclone check` without `--one-way` lists them), to be removed by hand if they matter. If Garage
   cannot be read, those writes are lost: tell the owner before going back. A new attempt starts with an emptied Garage
   bucket at step 1. The R2 mirror resumes only when its source is the bucket the consumer writes to and is complete.

All six have moved, and the old keys, buckets and datasets are gone ("Status"), so there is no way back to `s3d` (step 5): what is on Garage is the only
copy on the NAS. `kopiur` and `cnpg` are also in R2; the two restic buckets have no other copy ([backup](../backup.md)).

### zot

Packaged on 2026-12-24 (step 44) and in the host configuration (`nixos/modules/nas/zot.nix`), not deployed: until the install it stays in Docker on TrueNAS (home-ops `docker/nas/06-zot`). Read from its source at v2.1.24, the
release that runs today, and tested in local containers ("Status").

- **Package:** `pkgs/zot` is the release's own binary, not a build from source and not the image: one hash, which Renovate updates with the version, where a source build has three
  to fill in by hand and the image would need a container engine on the NAS for this alone. The binary and today's image come from the same commit with the same
  extensions (web interface, search, sync, `mgmt` and `userprefs` among them); the build stops when a release lacks one of those five.
- **Version:** at the install the package must not be older than the tag in home-ops `docker/nas/06-zot`, so that no zot starts on newer data. Renovate updates both.
- **User:** `zot`, 2002:2002, next to `media` (2000) and `paperless` (2001); nothing above and no static id of nixpkgs has it. Today's image runs as root and writes its files as
  root, so change the owner of everything: `chown -R 2002:2002 /mnt/tank/apps/zot`, after which `find /mnt/tank/apps/zot ! -uid 2002` finds nothing. Looking for uid 1000 is not enough.
- **Data:** `/mnt/tank/apps/zot/data`, unchanged. The deduplication cache (`cache.db`) keeps paths relative to it, and zot started on the data under this path instead of the
  container's `/var/lib/registry`. Logins (`_sessions`) and API keys (`meta.db`) stay valid.
- **Unit:** `zot serve <config.json>` as that user. It needs no capability, no `/tmp` and no writable path but the data, starts after the mount of `tank/apps`
  (`RequiresMountsFor`) and does not need Pocket ID to start: without it only the login fails (503) and works again once it is back.
- **Configuration:** home-ops' `config.json` holds no secret, so it can be in the Nix store. It keeps everything (access rules, retention, the two mirrors, timeouts) but five values: `storage.rootDirectory`
  `/mnt/tank/apps/zot/data`, `http.address` `127.0.0.1` (Caddy is in front: `sites.registry`, upstream `127.0.0.1:5000`), and the paths of the three files below.
- **Credentials:** three files from `mySystem.openbaoAgent.secrets`, owner and group `zot`, mode `0400`, `units = [ "zot.service" ]`. The two JSON files are named `.json`: zot reads them by their extension. All exist and are kept; zot needs no new one:

  | Name at the issuer | Issuer | Stored at | File, and the setting that names it |
  |---|---|---|---|
  | password of the user `admin` (bcrypt hash) | none: a line in the file | `kv/hosts/nas/zot#htpasswd` | the value as it is; `http.auth.htpasswd.path` |
  | none (random values) | generated, not issued | `kv/hosts/nas/zot#session_keys` | the value as it is, JSON with `hashKey` and `encryptKey`; `http.auth.sessionKeysFile` |
  | OIDC client `zot` | Pocket ID, by home-ops' `PocketIDOIDCClient` and `PushSecret` | `kv/cluster-push/pocket-id-zot#client_id`, `#client_secret` | `{"clientid": "…", "clientsecret": "…"}`; `http.auth.openid.providers.oidc.credentialsFile` |

  The callback stays `https://registry.greyrock.io/zot/auth/callback/oidc`, so the client does not change. home-ops' `scripts/openbao/nixos_hosts.yaml` has to list `cluster-push/pocket-id-zot`
  for `nas`; `kv/hosts/nas/*` is in the host's policy anyway.
- **Nothing can push today:** the rules let only the user `registry-push` push, and only to `todd/**`, but `htpasswd` has the single user `admin`, who may only read. The registry holds only
  `docker-hub/` and `ghcr/`, the mirrors the cluster nodes pull through. If something is to push one day, the owner mints a password for `registry-push`: its bcrypt line goes
  into `kv/hosts/nas/zot#htpasswd`, the password to a path of the one consumer that pushes.

## Host configuration

`nixos/hosts/nas` with the modules in `nixos/modules/nas/`, written on 2026-12-24 (step 45). Nothing of it is deployed. Facts it rests on were read on the
NAS that day by one read-only script, run at the owner's word (`truenas_admin`, exit code 0), and from Prometheus.

| Part | Where | What is particular |
|---|---|---|
| Hardware, disk | `hardware.nix`, `disko.nix` | board ASRock Rack X570D4U-2L2T, Ryzen 5 5600G, UEFI. disko names only the boot NVMe, `nvme-SAMSUNG_MZ1LB1T9HALS-00007_S436NA0N765111`. `drivetemp` is loaded: the chassis fans follow the disks' temperatures |
| Network | `default.nix` | `enp36s0f0` by its MAC address `9c:6b:00:d2:9d:7d`, `10.1.20.12/24` and `10.1.25.21/32`, MTU 9000. Open: 22, 80 and 443; 2049, the exporters, OpenBao's metrics (9201) and comin from the cluster nodes; 179 from the two BGP peers |
| Pools | `zfs.nix` | each dataset is mounted by name at `/mnt/<dataset>` and no pool property changes, so TrueNAS can still import them. `zfs mount -a` is off, a dataset that is not listed is not mounted. A missing pool does not stop the boot; what needs it stays down. Scrub monthly, SMART self-tests weekly (short) and on the 15th (long) |
| NFS | `nfs.nix` | NFSv4 only: Prometheus counted no NFSv3 request in a week (137 million NFSv4) and the cluster mounts with 4.2 |
| BGP | `bgp.nix` | the settings of home-ops `docker/nas/00-frr` |
| OpenBao | `openbao.nix` | user `openbao`, 2003:2003. The API listens on `10.1.25.21:8200`, closed in the firewall; Caddy, the agent and the backup use it. Logs rotate nightly, 90 are kept |
| Garage, garage-ui, zot | `garage.nix`, `garage-ui.nix`, `zot.nix` | as their sections above say |
| Fans | `fans.nix`, `hosts/nas/coolercontrol/` | today's settings, on nixpkgs' CoolerControl, which is older than the container. The function type it no longer has is written as what both versions run it as (`Identity`) |

Two things the tests showed:

- **OpenBao's audit path stays `/openbao/audit/audit.log`.** The path is in the Raft data, and OpenBao opens that file before it reads the configuration: with
  another path in the configuration it unsealed and then stopped (`sanity check failed; unable to open`). The unit has the dataset's directory at the old path.
- **The agent does not go through Caddy here.** Caddy's own credentials come from the agent, so it would wait for itself at every boot. It uses `10.1.25.21:8200`, the
  address the AppRole `nas` is bound to. Its services wait for their secrets without a limit (owner, 2026-12-24; `mySystem.openbaoAgent.waitForServer`), where other
  hosts' give up after 5 minutes: after a power cut OpenBao is sealed until dns-01 is back, and nothing on the NAS works without it. A deployment that starts one of them
  while OpenBao is sealed waits too.

The configuration runs in a VM test, `nixos/tests/nas.nix`: pools made with `altroot=/mnt`, OpenBao data written by the release's own binary, and a second machine as
unlocker, cluster node, router, Pocket ID and R2. CI evaluates it and does not run it. To run it, on a machine with `/dev/kvm`:

```sh
nix build -L path:.#checks.x86_64-linux.nas
```

### Decisions

| Date | Decision |
|---|---|
| 2026-12-24 | Snapshots (owner): `tank/media` 14 daily and 2 monthly; `tank/apps` 24 hourly, 30 daily and 3 monthly; `tank/garage/data` and `drone/garage/meta` 7 daily |
| 2026-12-24 | `tank/iso` and `tank/homedirs` go (owner): not mounted by NixOS, destroyed at the install |
| 2026-12-24 | `coolercontrol.greyrock.io` stays, behind Caddy like the other names |

### Credentials

Nothing was minted or stored for step 45. Kept, all of them exist:

| Name at the issuer | Issuer | Stored at | Used by |
|---|---|---|---|
| none (random value) | generated, not issued | `kv/hosts/nas/garage#rpc_secret` | Garage |
| zot's three | see [zot](#zot) | `kv/hosts/nas/zot`, `kv/cluster-push/pocket-id-zot` | zot |
| R2 token limited to the bucket `home-ops-openbao-backups` (its label is in the path's metadata or the Cloudflare dashboard, not read here) | Cloudflare | `kv/hosts/nas/cloudflare-r2-openbao-backups#access_key_id`, `#secret_access_key`, `#endpoint` | OpenBao's nightly snapshot |
| none (age recipient; the private key is only in the owner's 1Password) | generated, not issued | `kv/hosts/nas/openbao-backups-age#public_key` | OpenBao's nightly snapshot |
| token `openbao-snapshot` | OpenBao on `nas` | the file `/mnt/tank/apps/openbao/backup/snapshot-token`, which stays on the dataset | OpenBao's nightly snapshot |
| seal token of the unlocker | OpenBao on `dns-01` | the owner's 1Password, `Unlocker dns-01 - seal token`; at the install `/var/lib/openbao-seal/seal-token`, root, `0400`, no trailing newline | OpenBao's seal |
| `Unseal CA - certificate` (public) | the owner's private CA | the owner's 1Password; at the install `/var/lib/openbao-seal/unseal-ca.crt` | OpenBao's seal, the snapshot job's certificate check |
| password of the web interface (a hash) | none | `/mnt/tank/apps/coolercontrol/config/.passwd`; copied to `/etc/coolercontrol/` at the install, before the daemon is reachable: without it CoolerControl takes its default password | CoolerControl |

To make before the install, by the owner or at the owner's word:

| Name at the issuer | Issuer | Stored at | Used by |
|---|---|---|---|
| `caddy - nas` (DNS edit on the zone `greyrock.io`) | Cloudflare dashboard, API tokens | `kv/hosts/nas/cloudflare-caddy#password` | Caddy |
| EAB key for a new ACME account (used by no other host) | Google Trust Services (`gcloud publicca external-account-keys create`) | `kv/hosts/nas/google-trust-services-eab-caddy#kid`, `#hmac` | Caddy |
| garage-ui's three | see [garage-ui](#garage-ui) | `kv/hosts/nas/garage-ui-admin-token`, `kv/hosts/nas/garage-s3-garage-ui`, `kv/cluster-push/pocket-id-garage-ui` | garage-ui |
| a new `secret_id` of the AppRole `nas` (bound to `10.1.25.21/32`, as today) | OpenBao on `nas` | `kv/admin/approle/nas`; at the install `/var/lib/openbao-agent/approle/` | the OpenBao agent |

home-ops' `scripts/openbao/nixos_hosts.yaml` gets the entry `nas` with `cluster-push/pocket-id-zot` and `cluster-push/pocket-id-garage-ui`. No longer read after the
install, so revoked and soft-deleted then: `kv/hosts/nas/cloudflare-traefik`, `kv/hosts/nas/google-trust-services-eab`, `kv/hosts/nas/technitium-dexd`, `kv/ansible/nas/doco-cd`.

## Risks and order

- **OpenBao is here.** Every machine and the cluster's ExternalSecrets read from it. While the NAS is
  down, nothing new can read a secret; running services keep what they rendered. Before the install,
  snapshot OpenBao (Raft); dns-01's unlocker must be up so OpenBao unseals on NixOS. The owner picks
  when.
- **Pool import.** NixOS's ZFS must support every feature the pools have active; the ZFS of `nixpkgs-stable` does
  (compared 2026-12-24, "Status"). The pools are never upgraded during the move; a failed install is rolled back by
  reinstalling TrueNAS on the boot NVMe and importing them. That works as long as the TrueNAS release knows every active
  feature, as the present one does: do not reinstall an older one without comparing again.
- **Install:** on the boot NVMe only (disko must name it by its stable device id); the data disks are
  not touched. The owner boots the NixOS installer from USB.
- **S3 first:** the consumers are on Garage and have run on it without trouble before the install ("S3" above).
- **Order:** after the other hosts, so comin, the openbao-agent module, the DNSEndpoint names and the CI
  host builds are proven first.

## Status

A box is ticked only when it was verified; the line says how. Each open item is a session of its own, in this order.

- [x] Inventory from TrueNAS (step 33), written under "Inventory from TrueNAS". 2026-12-23: one read-only script, run over SSH
  as `truenas_admin` at the owner's word, ended with exit code 0 and no command failed: `zpool list`, `zpool status -P`,
  `zfs list`, `zfs get -s local,received all`, `exportfs -v`, and `midclt call` of `sharing.nfs.query`, `nfs.config`,
  `user.query`, `group.query`, `pool.snapshottask.query`, `replication.query`, `pool.scrub.query`, `cronjob.query`,
  `initshutdownscript.query`, `s3.config`, `sharing.s3.query`, `s3.accesskey.query`, `alertservice.query`,
  `alertclasses.config`, `alert.list` and `service.query`, each limited to named fields without credentials. Compared with home-ops:
  the ten media mounts and the paperless one match the two exports, and the running containers match `docker/nas`.
- [x] A finished scrub of `tank` and `drone` without errors before the install ("Tasks"). The owner started both by hand on 2026-12-23. `sudo zpool status`:
  `drone` `scrub repaired 0B in 00:01:04 with 0 errors on Wed Dec 23 11:31:03 2026`, `tank` `scrub repaired 0B in 09:10:10 with 0 errors on Wed Dec 23
  20:40:11 2026` (paused while the buckets moved), no device with a read, write or checksum error in `tank`.
- [x] Garage runs on TrueNAS in Docker (home-ops `docker/nas/04-garage`) beside `s3d`, set up as "Garage's setup" says:
  six empty buckets, one key per consumer in OpenBao, and a test object written, read and deleted through
  `garage.greyrock.io`. No consumer moves yet. 2026-12-23, home-ops #1910:
  - version: `garage_2` in the locked nixpkgs is 2.6.0 (`scripts/nix-in-container.sh eval`), the container `garage v2.6.0`
    (`garage --version`);
  - `docker ps`: `garage` healthy; only it and doco-cd started in this step, every other container kept its uptime;
  - `garage bucket list`: the six buckets; `garage key list`: the eight keys; `rclone lsf` with each key on its bucket: 403 for
    all eight, and each secret's hash differs from the old S3 key's;
  - with a temporary key and bucket, `rclone copy` of a 64M (multipart) and a small object to `https://garage.greyrock.io`, both read
    back with the same SHA-256, and again after `docker rm -f garage` and doco-cd's new container; then objects, bucket and key
    deleted (the key answers 403);
  - `https://s3.greyrock.io/` still answers `AccessDenied` (403) from `s3d`.
- [x] The consumers moved to Garage one at a time ("Moving the buckets"), each checked. This may take several sessions;
  tick each bucket when its check passed:
  - [x] `claude-sync`, 2026-12-23 (home-ops #1911, nix-config #165):
    - route tested first in local containers (the NAS's Traefik and Garage images, a second Garage as `s3d`): signed requests of rclone
      and claude-sync reached the right service, keys with `${HOME}`, multipart and batch delete included;
    - claude-sync stopped on both desktops by moving `~/.claude-sync/config.yaml` away, after a last pull and push to `s3d`;
    - `rclone copy` with a temporary key; `rclone sync --dry-run` and `rclone sync`: nothing to transfer or delete; `rclone check` and
      `rclone check --download`: `0 differences found`, 1049 matching files. The temporary key was deleted afterwards (403);
    - `bucket info claude-sync`: `RW` for the two desktops' keys and no other; each of them gets 403 on `niks3-cache`;
    - an unsigned request to `https://s3.greyrock.io/<bucket>` gets Garage's error for `claude-sync` and `s3d`'s for the other five;
    - with the new keys (compared by hash) and no conflict: `todds-workstation` pushed 1 file and pulled 1047; `todds-desktop` pushed 1
      and pulled 1048; the file it pushed was only in Garage and `todds-workstation` pulled it.
  - [x] `niks3-cache`, 2026-12-23 (home-ops #1914):
    - rehearsed first in local containers (niks3, Traefik and Garage at the deployed versions, a second Garage as `s3d`): presigned and multipart
      uploads, substitution of paths from before and after the move, garbage collection with batch delete and an aborted upload, all through
      the path rule; an old key gets 403 on the moved bucket;
    - `rclone copy --metadata` with a temporary key while niks3 ran: 17101 objects, 16.416 GiB, no error;
    - niks3 stopped for 6 minutes: no `Flake check` job running or waiting (upload URLs stay valid for 5 hours), `flux suspend` of the
      Kustomization and the HelmRelease `dev/niks3`, the deployment scaled to 0. Its garbage collection only calls that server. No pending
      push or multipart upload in its database;
    - `rclone sync --dry-run` and `rclone sync`: nothing to transfer or delete; `rclone check --download`: `0 differences found`, 17101 matching
      files; size, `Content-Type` and `Content-Encoding` equal for all 17101. The temporary key was then deleted (403);
    - `bucket info niks3-cache`: `RWO` for `niks3` and no other key. An unsigned request to `https://s3.greyrock.io/<bucket>` gets Garage's error
      for `claude-sync` and `niks3-cache`, and `s3d`'s for the other four and for `niks3-cachex`;
    - the Secret `niks3-s3` equals `kv/cluster/garage-s3-niks3` and differs from the old key (hashes); only then was the HelmRelease resumed, which
      started niks3: `Installed lifecycle rule aborting incomplete NAR uploads`;
    - `todds-workstation` substituted two paths from `https://niks3.greyrock.io` into an empty store (`nix copy`, signature checked, `nix store
      verify`);
    - CI (run 9152, a throwaway pull request #167, closed): `Uploading 9 paths … (3394 already cached)`, `Upload complete`, and 36 more
      objects in the Garage bucket. They were small enough for single uploads: a multipart upload is only proven in the rehearsal;
    - afterwards files changed on `s3d` for `cnpg`, none for `niks3-cache` or `claude-sync`, and Garage's `cnpg` and `kopiur` are empty.
  - [x] `restic-todds-workstation`, 2026-12-23 (home-ops #1915):
    - rehearsed first in local containers (the NAS's Traefik and Garage images, a second Garage as `s3d`, the workstation's own restic over TLS):
      init, backup, `forget --prune`, `check --read-data` and restore before and after the copied repository switched by the path rule, with the
      same cache and with an empty one; no request had `If-Match` or `If-None-Match`; keys on the wrong side get 403 and an `init` with one writes nothing;
    - `rclone copy --metadata` with a temporary key: 1373 objects, 21.742 GiB, no error. The backup was stopped as
      [backup](../backup.md#stopping-it) says; no restic process, no object under `locks/`;
    - `rclone sync --dry-run` and `rclone sync`: nothing to transfer or delete; `rclone check --download`: `0 differences found`, 1373 matching files;
      size, `Content-Type` and `Content-Encoding` equal for all. The temporary key was then deleted (403);
    - `bucket info restic-todds-workstation`: `RW` for the key of that name and no other. An unsigned request to `https://s3.greyrock.io/<bucket>` gets Garage's
      error for the three moved buckets, and `s3d`'s for the other three and for `restic-todds-workstationx`;
    - `/etc/restic/home.env` written again: URL and password unchanged, the S3 key equals `kv/workstation/garage-s3-restic-todds-workstation` and differs from
      the old one (hashes);
    - `restic-home snapshots` listed the four old snapshots from Garage; then the unit ran with `Result=success`: snapshot `5139bfae` (833.543 MiB
      stored), `forget --prune` removed that day's earlier one, the 1% check passed; `restic-home check`: `no errors were found`; `~/.config/fish` restored,
      `diff -r` printed nothing; no lock left; the timer is active again;
    - `5139bfae` is in the Garage bucket and not on `s3d`, whose copy still has 1373 objects. `s3d` still gets `cnpg` and `kopiur` writes, Garage's `cnpg`,
      `kopiur` and `restic-todds-desktop` are empty; claude-sync's bucket lists and niks3 serves a nar.
  - [x] `restic-todds-desktop`, 2026-12-23 (home-ops #1916). restic, Garage and Traefik had the versions of the rehearsal for
    `restic-todds-workstation`, so it was not repeated; no object is above 200 MiB (largest 24.3 MB):
    - `rclone copy --metadata` with a temporary key, run on `todds-desktop`: 10255 objects, 164.291 GiB, no error. The backup was stopped as
      [backup](../backup.md#stopping-it) says; no restic process, no object under `locks/`. A deployment started the timer again 5 minutes
      later; without `home.env` no backup ran;
    - `rclone sync --dry-run` and `rclone sync`: nothing to transfer or delete; `rclone check --download`: `0 differences found`, 10255 matching files;
      size, `Content-Type` and `Content-Encoding` equal for all. The temporary key was then deleted (403);
    - `bucket info restic-todds-desktop`: `RW` for the key of that name and no other; the key gets 403 on `restic-todds-workstation` and `cnpg`. An
      unsigned request to `https://s3.greyrock.io/<bucket>` gets Garage's error for the four moved buckets, and `s3d`'s for `cnpg`, `kopiur` and
      `restic-todds-desktopx`;
    - `/etc/restic/home.env` written again: URL and password unchanged, the S3 key equals `kv/workstation/garage-s3-restic-todds-desktop` and differs from
      the old one (hashes);
    - `restic-home snapshots` listed the four old snapshots from Garage; then the unit ran with `Result=success`: snapshot `5db76b3c` (112.428 MiB
      stored), `forget --prune` removed that day's earlier one, the 1% check passed; `restic-home check`: `no errors were found`; `~/.config/fish` restored,
      `diff -r` printed nothing; no lock left; the timer is active;
    - `5db76b3c` is in the Garage bucket and not on `s3d`, whose copy still has 10255 objects. `s3d` still gets `cnpg` and `kopiur` writes, Garage's `cnpg` and
      `kopiur` are empty; claude-sync's and `restic-todds-workstation`'s buckets list with their Garage keys and niks3 serves a narinfo.
  - [x] `cnpg`, with `offsite-sync`, 2026-12-23 (home-ops #1920). Seven clusters: `forgejo`, `niks3`, `bookorbit`, `miru`, `netbox`, `unimus`, `miniflux`:
    - rehearsed first in local containers (the NAS's Traefik and Garage images, a second Garage as `s3d`, PostgreSQL with the Barman of the deployed
      sidecar, over TLS): WAL archiving, base backups, 30-day retention (it removed only a backup older than the window, although every copied object was new) and
      restores of a copied and of a new backup, whose table equalled the source; no request had `If-None-Match`; an old key on Garage, a new key on `s3d` and
      a new key without access all get 403; the way back (`rclone copy`, `check --one-way`) worked;
    - `rclone copy --metadata` with a temporary key, run on `todds-desktop` while the databases archived: 7.354 GiB in 7 minutes, no error;
    - `offsite-sync` suspended (Kustomization, HelmRelease, CronJob; no job running), then archiving held from 14:36 to 14:39 ("Moving the buckets", step 3): all seven
      Secrets had the new key, `pg_stat_archiver` showed failures and one segment waiting in each, and `s3d`'s listing did not change any more;
    - `rclone sync --dry-run`: the six WAL files written since the copy, no deletion; after the sync `rclone check --download`: `0 differences found`, 21244
      matching files; size, `Content-Type` and `Content-Encoding` equal for all. The temporary key was deleted at the end (403);
    - `bucket info cnpg`: `RW` for `cnpg`, `R` for `offsite-sync-cnpg` and no other. An unsigned request to `https://s3.greyrock.io/<bucket>` gets Garage's error for the
      five moved buckets, and `s3d`'s for `kopiur` and `cnpgx`;
    - all seven Secrets equal `kv/cluster/garage-s3-cnpg`, `offsite-sync`'s equals `kv/cluster/garage-s3-offsite-sync-cnpg`, and both differ from the old key
      (hashes). `ContinuousArchiving` is `True` and nothing waits in any cluster; each one's held segment and the next one are in Garage, and `s3d`'s listing is still the one from the hold;
    - a base backup of `miniflux-postgres` completed, and a throwaway cluster recovered from Garage had the same row count in every table; it was deleted with its volume;
    - `offsite-sync` by hand, dry run first: 493 objects copied, no error, 1357 deleted, all under `pocket-id-postgres-pg18`, whose cluster and folder were removed that
      day (home-ops #1908); R2 then lists the seven clusters only. The CronJob is active again;
    - `claude-sync`, `niks3-cache` and both restic buckets list with their Garage keys and niks3 answers; `kopiur` lists with its old key, its snapshots succeed and Garage's
      `kopiur` is empty.
  - [x] `kopiur`, with its replication to R2, 2026-12-23 (home-ops #1921). It is read and written by the operator's jobs in every namespace, the Kopia server behind
    `kopiur.greyrock.io` and `RepositoryReplication/r2`, all with the Secret `kopiur-nas-secret`:
    - rehearsed first in local containers (the NAS's Traefik and Garage images, a second and a third Garage as `s3d` and R2, the deployed mover image's Kopia, over TLS): snapshots,
      restores of a copied and a new snapshot (`diff -r` empty), full maintenance with and without its safety margins, `snapshot verify` of every file, `sync-to --delete` and the Kopia server, before and after the
      path rule; no request had `If-None-Match`, `If-Match` or an object lock header and none was multipart; an old key on Garage, a new key on `s3d` and a new key without access all get 403 and
      write nothing; the way back (`rclone copy`, `check --one-way`) worked;
    - `rclone copy --metadata` with a temporary key, run on the NAS while the snapshots ran: 48.788 GiB in 10 minutes, no error;
    - held from 15:08:09 to 15:11:52 ("Moving the buckets", step 3): no kopiur job, no Snapshot being deleted, no server pod, and `s3d`'s listing did not change any more;
    - `rclone sync --dry-run`: the 104 objects written since the copy, no deletion; after the sync `rclone check --download`: `0 differences found`, 26627 matching files;
      size, `Content-Type` and `Content-Encoding` equal for all. The temporary key was deleted at the end (403);
    - `bucket info kopiur`: `RW` for `kopiur` and no other. An unsigned request to `https://s3.greyrock.io/<bucket>` gets Garage's error for all six buckets, and `s3d`'s for `kopiurx`;
    - `kopiur-nas-secret` in all eleven namespaces equals `kv/cluster/garage-s3-kopiur` and differs from the old key (hashes); only then was the repository resumed;
    - a snapshot of `atuin` by hand and the scheduled ones since (all 33 apps, 25 of them started by hand) succeeded, with new objects in Garage; `s3d`'s listing is still the one from the hold;
      `atuin` restored into a throwaway volume was equal to the live one (`diff -rq`); the Kopia server is connected and lists its 35 sources;
    - WAL of all seven database clusters archived after a `pg_switch_wal`; `offsite-sync` by hand copied 30 objects and deleted none; `claude-sync` pushed, `restic-home snapshots`
      listed on `todds-workstation`, the other restic bucket lists with its key, and niks3 serves a narinfo.
  - [x] The replication of `kopiur` to R2 from Garage: a dry run of the same `sync-to` found `0 BLOBs to delete` and no blob only in R2, then
    `RepositoryReplication/r2` was started by hand on 2026-12-23 at 15:14. It uploaded the whole repository once, because the copy gave every blob a new time
    ("Garage's setup"). The restarts for the clean-up ended its first pod at 15:30; the second one succeeded at 18:29 (`status.phase` `Succeeded`,
    `lastReplicated` 23:29:36 UTC). Names and sizes of both sides compared at 18:32: R2 has 27187 objects, 48.94 GiB; every blob it lacks was written to Garage after that pod
    started, and only `kopia.maintenance`, which changes all the time, differs. `status.manualRun.phase` still said `Running` at 20:42, two hours after the job had succeeded, and still does,
    but it does not block the schedule: on 2026-12-24 job `r2-repl-1798106400` started at 05:00:01 (`kube_job_status_start_time`), `lastReplicated` is 10:18:48 UTC and
    `status.phase` `Succeeded`.
  - [x] Cleaned up, 2026-12-23 (the owner did not wait for R2, a copy of a backup):
    - no reader of an old path in either repository or in any ExternalSecret; each of the seven old keys matched its OpenBao path and was still accepted by `s3d`,
      then was deleted (`midclt call s3.accesskey.delete`); `s3d` answers 403 `InvalidAccessKeyId` to all seven and `s3.accesskey.query` is empty;
    - `kv/cluster/truenas-s3-kopiur`, `kv/cluster/truenas-s3-cnpg`, `kv/cluster/truenas-s3-nix-cache` and `kv/workstation/claude-sync-<hostname>` of both desktops
      soft-deleted; `kv/workstation/backup-<hostname>` of both has a version 2 with only `repository` and `password`, unchanged (hashes);
    - `garage-s3` without paths (home-ops #1923), then `truenas-s3` out of Traefik (#1924), in that order so that the name always had a router: `/kopiurx` and `/` get
      Garage's error too, the record is `10.1.25.21` and the certificate is the same one (Traefik ends TLS);
    - afterwards OpenBao, zot, CoolerControl and niks3 answer, `ClusterRepository/nas` is `Ready`, new snapshots succeed and WAL archiving is `True` in every cluster;
    - home-ops' docs name Garage. The users in the table under "Users and groups" stay until the install.
- [x] The old buckets and the datasets `drone/s3` and `tank/s3` deleted by the owner, 2026-12-23, after a check that they held only the six buckets and had no snapshot, clone,
  share, task or Docker mount. Afterwards `zfs list` finds neither, `sharing.s3.query` is empty, `drone/garage/meta` and `tank/garage/data` are there and Garage is healthy without a restart.
  `s3d` itself still runs with nothing to serve (`service.query`: `RUNNING`, enabled); it goes with TrueNAS.
- [x] ZFS feature flags of `tank` and `drone` compared with the nixpkgs ZFS release (step 42), 2026-12-24: it supports every feature of both pools, so
  no feature flag stops a read-write import. Not tested by an import; that is the install.
  - On the NAS, read-only (`sudo zpool get -H -o name,property,value all tank drone`, `zfs version`, `/sys/module/zfs/features.pool`): ZFS 2.4.4; both pools have all
    47 features it knows, none `disabled` and none `unsupported@`; `compatibility` and `readonly` are `off`; both pools are `ONLINE` without errors.
  - Active on both (14): `empty_bpobj`, `lz4_compress`, `spacemap_histogram`, `enabled_txg`, `hole_birth`, `extensible_dataset`, `embedded_data`,
    `userobj_accounting`, `project_quota`, `spacemap_v2`, `log_spacemap`, `zilsaxattr`, `head_errlog`, `vdev_zaps_v2`. `large_blocks` is active on `tank` only
    (15 in all) and enabled on `drone`. The other 32 are enabled and not in use.
  - The locked `nixpkgs-stable` has ZFS 2.4.5 as `boot.zfs.package`, its kernel module for the default LTS kernel is the same release and not marked broken
    (`scripts/nix-in-container.sh eval` on `dns-01`), and nixpkgs adds no patch to the module.
  - OpenZFS source at tag `zfs-2.4.5`: `module/zcommon/zfeature_common.c` registers the same 47 feature GUIDs as the NAS's module (`diff` of the two lists is
    empty) and is identical to the file at `zfs-2.4.4`. An import is refused for a feature only if it is active and not registered (`spa_features_check` in
    `module/zfs/zfeature.c`, called for read and for write by `spa_ld_check_features` in `module/zfs/spa.c`).
- [x] S3 service chosen: Garage with garage-ui; MinIO ruled out (owner, 2026-12-21). It replaces `s3d` on TrueNAS,
  before NixOS (owner, 2026-12-23).
- [x] garage-ui packaged with Pocket ID login and its own S3 key and admin token ("garage-ui"; step 43), 2026-12-24. Not deployed; it goes to `garage.greyrock.io` with the
  host configuration, and the S3 API is then only `s3.greyrock.io`.
  - Its flake's package built with the locked `nixpkgs-stable` (`scripts/nix-in-container.sh build`); `pkgs/garage-ui` gives the same store path
    (`jcs93pm6…-garage-ui-0.15.1`), and a wrong `version` for the hash stops with `NAR hash mismatch`.
  - Renovate, run locally (`--platform=local --dry-run=lookup`) with `version` set to 0.15.0: the regex manager proposes 0.15.1 (tested with the datasource `git-tags`, because
    `github-tags` needs a token); the same release as a flake input got no version and no update.
  - That build in local containers with a throwaway Garage 2.6.0 and Pocket ID 3.4.0, with the token and key above. Without a login every `/api/v1` route tried answered
    401, a forged cookie too, and the password and token logins 404. A member of `garage-admins` logged in, listed both buckets, read an object, set a quota, created and deleted an empty
    bucket and logged out through Pocket ID; deleting an object and a bucket with content was refused. A user outside the group got 403 at the callback and no session.
  - Admin token scopes on that Garage: one with `GetKeyInfo` got another key's secret; the list above gets 403 for keys and grants. The token was not in garage-ui's log.
  - Not tested: the NixOS unit running, and anything on the NAS.
- [x] zot packaged ("zot"; step 44), 2026-12-24. Not deployed.
  - Neither locked nixpkgs has zot (`scripts/nix-in-container.sh eval`), its repository has no Nix file, and nixpkgs' pull request #461755 was an open draft.
  - `pkgs/zot` built with `scripts/nix-in-container.sh build`; the binary and today's image report the same commit (`03c9d02`), Go version and extensions (`--version`). The tag of one release with the hash of
    another stops with `hash mismatch`.
  - Renovate, run locally (`--platform=local --dry-run=lookup`) with the previous release in `package.nix`: the new regex manager proposes v2.1.24 and the SHA-256 now in the file. GitHub's API was a local
    stand-in with its release data, because that datasource needs a token.
  - Local containers with home-ops' `config.json` (only the host names changed), a throwaway Pocket ID 3.4.0, and Caddy for TLS. Today's image was filled first: two pushed images, one pulled through from each
    mirror, a login and an API key. Then the package ran on a copy of that data as 2002:2002, on `127.0.0.1`, with a read-only root and no capabilities.
  - The same 15 requests as eight callers (no login, wrong password, `admin`, `registry-push`, a member's session, a forged session, the member's API key, a wrong API key) gave the same answers on both. Without a login: reading,
    searching and the web interface work, every push and delete is 401. `admin` gets 403 for both; `registry-push` pushes to `todd/` only; a member of `registry-ui-users` deletes but cannot push.
    A user outside that group is stopped at Pocket ID.
  - `skopeo` pulled the images from before, pushed one and pulled it back with the same manifest, and pulled a new one through the mirror. The old session and API key worked, also after a restart; none of the
    credentials was in the log. Today's image then started on the data the package had written, so the way back works.
  - Not tested: the systemd unit, the files from the OpenBao agent, and the NAS's own data.
- [x] Host configuration in this flake, evaluated and built in CI (step 45): "Host configuration" says what it sets, with the decisions and the credentials. 2026-12-24: the
  flake check passes, `Flake check` builds `nas` before a merge like every host, and the VM test (`nixos/tests/nas.nix`) ended with exit code 0. It showed: without the pools the machine
  boots and answers SSH; the four datasets mount under `/mnt`, `tank/iso` does not, and no `mountpoint` changes; OpenBao tries again until the unlocker is there, then opens
  data written by the release's own binary, and the services that wait for its secrets start; the AppRole `nas` is refused from another machine through Caddy, also with a
  forged `X-Forwarded-For`; zot and garage-ui run with their files from the agent; an object written and read with an S3 signature through Caddy; both
  exports mount with NFS 4.2, write as 2000 and 2001, and refuse NFSv3 and another client; the peer learns `10.1.25.21/32`; the snapshot arrives encrypted in the S3 stand-in and
  opens; the audit log rotates; sanoid takes its snapshots; CoolerControl finds `BMC Fans` under the id its settings name. The seven servers' and `andys-desktop`'s
  systems are the same derivations as before the change. Not tested, because only the machine can show it: the open item "Checked on the machine" below, and SMART
  (the VM has no such disk).
- [x] OpenBao Raft snapshot taken and shown to restore (step 46), 2026-12-24: `nas-20261224T152810Z.snap.age` in the R2 bucket `home-ops-openbao-backups`, 235219 bytes
  encrypted, 233512 bytes decrypted. The owner ran home-ops' restore drill (`scripts/openbao/README.md`, "Restore drill"; `scripts/openbao/nas-restore-check.sh`) from `todds-workstation`:
  - `docker exec openbao-backup /backup/backup.sh now` took and uploaded it; it was read back from R2, decrypted with the age key in the owner's 1Password and streamed to the NAS,
    where it had the 233512 bytes the job reported;
  - the script ended with exit code 0: a throwaway OpenBao (the running container's image, 2.7.4) unsealed through dns-01's unlocker, restored the snapshot, unsealed again
    with the restored data, and the snapshot job's token renewed against it, which only the NAS's own data accepts;
  - afterwards no `/run/openbao-restore*` and no throwaway container was left, the running OpenBao had the same start time as before (2026-12-22T21:27:59Z, 0 restarts), and
    `https://bao.greyrock.io/v1/sys/health` answered 200. The decrypted snapshot was never on the workstation's disk.
  - The script deletes the snapshot file only once it has started: when it stops at its first checks (not a snapshot, or a container of that name exists),
    delete `/run/openbao-restore.snap` by hand.
- [ ] Install runbook in this page (step 47), as every server had one before its install ([servers](README.md#installing)).
- [ ] OpenBao Raft snapshot taken again right before the install, and its restore checked the same way: OpenBao keeps changing until then, so the one above will be out of date.
- [ ] Install on the boot NVMe; pools imported; NFS, S3 (Garage on the data it had on TrueNAS), OpenBao,
  registry, Caddy and BGP checked.
- [ ] On the pools, in the same session, once they are imported and before the services start ("Host configuration"):
  - [ ] `chown -R 2003:2003` on `/mnt/tank/apps/openbao/data` and `/mnt/tank/apps/openbao/audit` (`100:1000` today); `backup/` stays root's;
  - [ ] the seal's two files and the AppRole's two placed, CoolerControl's `.passwd` copied ("Credentials");
  - [ ] `tank/iso` and `tank/homedirs` looked at once more and destroyed, `drone/ix-apps` and `drone/.system` once the move is settled.
- [ ] Checked on the machine, because no test could: the certificate from Google Trust Services, the fans through the BMC with every disk's temperature
  found, jumbo frames, and both BGP sessions. An alert on `zfs_scrub_last_end_timestamp_seconds` and `zfs_scrub_last_errors` in home-ops.
- [ ] Uid 1000 freed for `todd` in the same session as the install ("Users and groups"; owner, 2026-12-23):
  - [ ] paperless scaled to 0, `/mnt/tank/apps/paperless` looked at (the owner says it is empty) and `chown -R 2001:2001`, the export with
    `anonuid=2001,anongid=2001`;
  - [ ] home-ops `kubernetes/apps/selfhosted/paperless`: `USERMAP_UID: "2001"` and `USERMAP_GID: "2001"` with its comment corrected, merged.
    Both sides must match: at every start the image runs `find … -exec chown paperless:paperless` over its export and consume
    directories (`init-folders/run`), which are on this export. Checked by a test file dropped into `incoming` and consumed;
  - [ ] zot's data `chown`ed to 2002:2002 ("zot"); then `find /mnt/tank /mnt/drone -xdev -uid 1000` on each dataset finds nothing.
- [x] `s3d`'s on-disk layout read: plain object files under `/mnt/<pool>/s3/<b>/s3data/`, one dataset
  per bucket, six buckets on `drone` and `tank` (`ls`, `find` and `/etc/truenas_s3/buckets.conf` on the NAS, 2026-12-21).
- [ ] home-ops `docker/nas`, `ansible/nas` and the docs that name TrueNAS updated in a PR.
- [ ] Cleaned up in the same session ([servers](README.md#how-this-work-runs), [Cleanup checklist](README.md#cleanup-checklist-every-host)):
  `dexd-nas` and `kv/hosts/nas/technitium-dexd`, and every other secret only the TrueNAS
  apps or Docker stacks read; Cloudflare tokens revoked by the owner. Found 2026-12-22 under `kv/hosts/nas/`, each kept
  only if the NixOS host reads it: `cloudflare-r2-openbao-backups` (R2 token), `cloudflare-traefik` (Cloudflare token; goes with Traefik, Caddy gets its own),
  `google-trust-services-eab`, `openbao-backups-age`, `zot` (kept, "zot"); `kv/ansible/nas/doco-cd` (goes).
