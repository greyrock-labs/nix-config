# NAS: from TrueNAS SCALE to NixOS

**The NAS runs NixOS since 2026-12-24** ([Status](#status)). The move is settled and the way back to TrueNAS has ended (runbook step 18, 2026-12-24): there is nothing left to return to.

A separate item of the [servers plan](README.md): replacing TrueNAS SCALE on `nas` with NixOS from
this flake. It is planned apart from the other hosts because the NAS holds the data (two ZFS pools),
the S3 service the backups and caches use, and the OpenBao every other machine reads its secrets
from. The move is complete: read the section a task needs, not the whole page.

Last updated: 2026-12-24.

## What the NAS did under TrueNAS

What it does now is under "Host configuration", and how to operate it in home-ops `docs/nas/README.md`. Read from home-ops on 2026-12-21: `docker/nas/README.md` (removed in #1948), `docs/backups/README.md`,
`docs/nas/drive-inventory.md` and the cluster manifests. What only TrueNAS knows is under "Inventory from TrueNAS".

- **Hardware:** Supermicro SC846, 24 front bays. `10.1.20.12`, VLAN 20.
- **Pools:**
  - `tank`: 2x 12-wide raidz2, all 24 front bays. Media and documents; NFS to the cluster.
  - `drone`: 4x Intel SSD raidz1 on an internal enclosure. Holds Garage's metadata and data (`/mnt/drone/garage`).
  - `boot-pool`: one NVMe, TrueNAS's own. Replaced by the NixOS install.
- **NFS** to the cluster: `/mnt/tank/media` (ten mounts) and `/mnt/tank/apps/paperless`, server
  `nas.internal.greyrock.io`.
- **S3** (`s3.greyrock.io`): Garage, in Docker behind Traefik. TrueNAS's built-in S3 service (unit `truenas_s3`, binary `s3d`,
  `10.1.20.12:9000`) still runs, without a bucket, a key or a route. Buckets and users:
  - `kopiur`: cluster app backups (kopiur), mirrored to R2. On Garage since 2026-12-23.
  - `cnpg`: CloudNativePG backups, mirrored to R2 by `offsite-sync`. On Garage since 2026-12-23.
  - `niks3-cache`: this flake's binary cache; not mirrored, rebuildable. On Garage since 2026-12-23.
  - `restic-todds-desktop`, `restic-todds-workstation`: each desktop's `/home` backup
    ([backup](../backup.md)). On Garage since 2026-12-23.
- **doco-cd stacks** (`docker/nas/`):
  - `00-frr`: BGP announcement of `10.1.25.21/32` (Traefik's address) to `office-gw` and `office-crs309`.
  - `01-dexd`: Docker labels to Technitium records.
  - `02-traefik`: reverse proxy for `*.greyrock.io` on this host, including TrueNAS-run services.
  - `03-exporters`: node-exporter and smartctl-exporter.
  - `05-coolercontrol`: fan control.
  - `06-zot`: the container registry `registry.greyrock.io`.
  - `04-garage`: Garage, the S3 service that replaces TrueNAS's ("S3" below); all buckets are on it.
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
| `drone/garage/meta`, `drone/garage/data` | created after the inventory | `recordsize` 16K and 1M | gone with the pool on 2026-12-30; both are in `tank/garage/*` until RustFS replaces Garage. The data was in `tank/garage/data` until 2026-12-24 ("Garage's setup") |
| `tank/iso` | 2.18G | | one Fedora IoT image; destroyed on 2026-12-24 (owner) |
| `tank/homedirs` | 393K | | one folder of shell dotfiles; destroyed on 2026-12-24 (owner) |
| `drone/ix-apps` | 3.10G | mounted at `/mnt/.ix-apps` | Docker's data and TrueNAS's app catalogue; destroyed on 2026-12-24 (owner) |
| `drone/.system` | 2.67G | `mountpoint=legacy` | a TrueNAS update image, its configuration backups and netdata; destroyed on 2026-12-24 (owner) |

- Mountpoints are `/mnt/<dataset>` because TrueNAS imports pools with `altroot=/mnt` (`plugins/pool_/import_pool.py`); none is
  set on `tank` or `drone` themselves. Imported without it they mount at `/tank` and `/drone`, so the host configuration has to
  bring `/mnt` back: the NFS paths and the containers' directories depend on it.
- `acltype=nfsv4` is a TrueNAS addition: on Linux, OpenZFS treats it as `off` (`zfsprops(7)`). Only the `s3` datasets use it.
- `networking.hostId` is `4baf7f2e`, the NAS's present one (`hostid`): with the same id the pools import without force.
- Docker's named volumes were in `drone/ix-apps`: among them Traefik's `acme` (the wildcard certificate). It was not carried
  over: Caddy cannot read `acme.json` and gets its own certificate.
- `/home/truenas_admin` (OpenBao's seal token and CA, doco-cd's credentials) is not on `tank` or `drone`, so the install
  on the boot NVMe wipes it: the seal files come from the owner's 1Password instead, and a copy leaves the NAS first ([Install (step 48)](#install-step-48), steps 4 and 7).

### NFS exports

| Path | Clients | Every client becomes | Cluster |
|---|---|---|---|
| `/mnt/tank/media` | any host | `media:media`, 2000:2000 | ten mounts; every one of those apps runs as 2000:2000 |
| `/mnt/tank/apps/paperless` | any host | `paperless:paperless`, 2001:2001 since 2026-12-24 (`k8s:users`, 1000:100 before) | paperless |

Options from `exportfs -v`: both `rw,sync,wdelay,hide,secure,root_squash,all_squash,sec=sys` with `anonuid` and `anongid` as
above; `no_subtree_check` on `media` only, because `paperless` is a directory inside `tank/apps`, not a dataset. NFSv3 and
NFSv4, 12 threads, no Kerberos, no RDMA. The directories are owned by the same ids with mode `2775` and have no extended
ACL. On NixOS: `services.nfs.server.exports` with the same paths, `all_squash` and numeric ids, limited to the cluster's
nodes, which TrueNAS does not do today.

### Users and groups

| User | uid:gid | For | On NixOS |
|---|---|---|---|
| `media` | 2000:2000 | the media export | stays, same ids |
| `k8s` | 1000:100 (`users`) | the paperless export; a group `k8s` (1000) exists and has no member | goes, replaced by `paperless`, 2001:2001 (owner, 2026-12-23), so that `todd` is 1000 here as on every other host. Since 2026-12-24 nothing uses it: the export maps to a TrueNAS user `paperless` and the container runs as the same ids ("Status") |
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
| ZFS pools `tank`, `drone` | `boot.supportedFilesystems = [ "zfs" ]`, `boot.zfs.extraPools`, `networking.hostId` | imported as they are. No `zpool upgrade` was run during the move, so that TrueNAS could still import them; none has been run since |
| Snapshots: none today | `services.sanoid` | new; retention under [Decisions](#decisions) |
| Scrubs; no SMART tests today | `services.zfs.autoScrub`, `services.smartd` | self-tests are new |
| NFS exports | `services.nfs.server` (`nixos/modules/nas/nfs.nix`) | same paths and ids ("NFS exports"), NFSv4 only, for the cluster nodes only |
| S3 service | `services.garage`, with garage-ui | Garage replaces it on TrueNAS first, in Docker; NixOS takes over its data. See "S3" below |
| FRR | `services.frr` | same BGP session and announcement |
| Traefik | `mySystem.internalCaddy` (`nixos/modules/internal-caddy.nix`), one entry in `sites` per name | Caddy, not Traefik (owner, 2026-12-23), as on the resolvers and dns hosts. It serves `s3.greyrock.io` and `rustfs.greyrock.io` (RustFS and its Console), `garage.greyrock.io` (garage-ui), `bao.greyrock.io` and `registry.greyrock.io` on `10.1.25.21`, with a Cloudflare token of its own |
| dexd | not run | its names come from `mySystem.internalCaddy.sites` ([DNS records](../dns-records.md)) |
| node-exporter, smartctl-exporter | `services.prometheus.exporters.node`, `.smartctl` | node-exporter's ZFS collector has the pools' state; the last scrub's end and errors are a textfile metric (`nixos/modules/nas/zfs.nix`) |
| none | `services.prometheus.exporters.zfs` (trait `zfsExporter`) | new, port 9134: space of each pool and dataset (used, free, by snapshots, compression) and pool fragmentation, for the Grafana dashboard "ZFS" in home-ops. It runs unprivileged |
| CoolerControl | `programs.coolercontrol` (`nixos/modules/coolercontrol.nix`, trait `coolercontrol`) | settings per host in `mySystem.coolercontrol.settingsDir`; the NAS leaves `it87.enable` off, its fans are on the BMC: the container uses `ipmitool` and the script `fan` through a plugin (home-ops `docker/nas/05-coolercontrol`), which `nixos/modules/nas/fans.nix` (trait `bmcFans`) brings; the plugin is `pkgs/coolercontrol-custom-device` |
| zot | `pkgs/zot` with a systemd unit of its own | not in nixpkgs, no NixOS module; same data, own user. See "zot" below |
| OpenBao | `services.openbao` | same Raft data and transit seal config; nightly B2 snapshot as a systemd timer |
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

RustFS answers `s3.greyrock.io` and has every consumer ([design](nas-rustfs.md)). Garage still runs, on localhost only, until the clean-up
([plan](nas-rustfs-plan.md), task 11); what follows describes it as it was.

One node, replication factor 1. Chosen so that NixOS can take it over unchanged. It runs as home-ops `docker/nas/04-garage`;
how to operate it is in home-ops `docker/nas/README.md`, "Garage":

- **Version:** the container's tag is never newer than `garage_2` in this flake's locked `nixpkgs-stable` (the servers' release), and Renovate does
  not raise it past that before the install, so that NixOS never starts an older Garage on newer data. The cap is
  home-ops `.renovate/apps/garage.json5`, raised by hand after `nixpkgs-stable` has the newer version.
- **Datasets:** in `tank/garage/meta` and `tank/garage/data` until RustFS replaces Garage ([plan](nas-rustfs-plan.md), task 4). Before that both were on the SSD pool: metadata in `drone/garage/meta`, data in `drone/garage/data`, `recordsize` 16K and 1M,
  owned by `3006:3006` with mode `0700`. The data was on the hard drives, in `tank/garage/data`, until 2026-12-24, and moved because every
  write waits for the disk (`data_fsync`). That dataset, its parent `tank/garage` and the
  snapshots of the move were destroyed the same day (`zfs destroy`, each exit code 0).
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
- **Block size:** `block_size` is 10 MiB, not the default 1 MiB, because `data_fsync` waits for the disk once per block.
  Measured on `tank`, where the data was then, on 2026-12-24, one fsynced file per block, pool otherwise idle: 29 MiB/s with 1 MiB, 208 MiB/s with 10 MiB. Garage took 64 MB of new data in
  8.4 to 9.9 seconds with 1 MiB blocks. Test with new random data: Garage stores repeated blocks once, so sending the same file again looks fast.
  Objects written before the change keep their 1 MiB blocks and stay readable.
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
  | `restic-andys-desktop` | `kv/workstation/garage-s3-restic-andys-desktop` | restic on `andys-desktop` | read, write on `restic-andys-desktop` (made on Garage, nothing to move) |
  | `restic-todds-desktop` | `kv/workstation/garage-s3-restic-todds-desktop` | restic on `todds-desktop` | read, write on `restic-todds-desktop` |
  | `restic-todds-workstation` | `kv/workstation/garage-s3-restic-todds-workstation` | restic on `todds-workstation` | read, write on `restic-todds-workstation` |

- **garage-ui** was not needed for the move; it comes with NixOS, at `garage.greyrock.io` ("garage-ui" below).

Garage has no conditional writes (`If-None-Match`) and no object
lock (its known-issues page): check whether a consumer needs either before it moves. niks3 needs neither: it puts, gets, heads,
deletes (also in batches), presigns and makes multipart uploads, and its source expects Garage's answer to an abort. restic needs neither:
it puts, gets (also ranges), heads, lists and deletes single objects and asks for the bucket's location; it would make a multipart upload only
above 200 MiB (`internal/backend/s3/s3.go`), and its largest object in the two buckets is 24.3 MB. CloudNativePG's backup plugin
(`plugin-barman-cloud`, which runs Barman's `barman-cloud-*` commands) needs neither: Barman sends `If-None-Match` only from its own server's WAL
archiver (`wal_archiver.py`), and checks object lock only with an option the plugin does not set. It puts, gets, lists, deletes in batches and makes
multipart uploads; boto3 adds a CRC32 checksum as a trailer (`STREAMING-UNSIGNED-PAYLOAD-TRAILER`), which Garage accepts. kopiur reaches S3 only
through Kopia, which needs neither: `repo/blob/s3/s3_storage.go` puts with multipart off and a `Content-MD5` header, gets (also ranges), heads, lists and deletes single
objects, and uses object lock only when a retention is configured, which it is not.

A copy gives every object a new modification time. A consumer that compares it sees everything as new: claude-sync did, so each
desktop pushed before its first pull. niks3 does not: its garbage
collection goes by its database. restic does not either: its backend reads only names and sizes (`FileInfo`), and the age of a lock is in
the lock itself. Barman does not: retention goes by the times in `backup.info` and the WAL names. `offsite-sync` does not: it runs with `--size-only`.
Kopia compares it in two places, and neither loses data: its maintenance (`pack_gc.go`, `cleanup_logs.go`, `epoch_manager.go`) deletes only what is old
enough, so new times only delay a deletion, by a day for unreferenced packs and up to its 30 days for logs; and `kopia repository sync-to` copies every blob
that is newer at the source, so the first replication to R2 after a copy uploads the whole repository again.

A plain `rclone copy` drops the `Content-Encoding` header, and `rclone check` does not notice. niks3 needs it (its narinfos, listings and logs are
stored as zstd): copy with `--metadata` and compare the headers of both sides (`rclone lsjson -R --metadata`). `s3d` gives no checksums either, so
`rclone check` alone compares only sizes; `rclone check --download` compares the contents.

#### garage-ui

Runs on the NAS since 2026-12-24 (`nixos/modules/nas/garage-ui.nix`). `pkgs/garage-ui` builds a release with that release's own
`nix/package.nix` and the servers' nixpkgs. It is not a flake input, because Renovate does not move an input pinned to a tag
([dependencies](../dependencies.md#what-it-updates)). Read from its source at v0.15.1 and tested in local containers ("Status").

- **Garage:** it needs 2.1.0 or later (its README); the NAS runs 2.6.0. It needs Garage's admin API: NixOS sets
  `[admin] api_bind_addr = "127.0.0.1:3903"`, on localhost because `/metrics` there answers without a token. No `admin_token` in `garage.toml`: that one can do everything.
- **Login:** OIDC only, with `auth.admin` and `auth.token` off (their login routes then do not exist). Settings that worked with Pocket ID 3.4.0, the release
  home-ops runs: `issuer_url` `https://auth.greyrock.io`, scopes `openid email profile groups`, `role_attribute_path: groups`,
  `admin_role: garage-admins`, `username_attribute: preferred_username`, `email_attribute: email`, `name_attribute: name`, `cookie_secure: true`, and
  `server.root_url` `https://garage.greyrock.io`. Without `access_control` only members of the admin group get in; it refuses to start with OIDC and no admin role.
- **Pocket ID client:** confidential, `pkceEnabled` off (garage-ui sends no code challenge), callback `https://garage.greyrock.io/auth/oidc/callback`, logout callback
  `https://garage.greyrock.io/login`, `allowedUserGroups` `garage-admins`.
- **Admin token:** its own, limited to the 20 calls garage-ui makes (`internal/services/admin_v2.go`), not `*`, which could also make admin tokens:
  `GetClusterHealth,GetClusterStatus,GetClusterStatistics,GetNodeInfo,GetNodeStatistics,ListBuckets,GetBucketInfo,CreateBucket,UpdateBucket,DeleteBucket,ListKeys,GetKeyInfo,CreateKey,ImportKey,UpdateKey,DeleteKey,AllowBucketKey,DenyBucketKey,AddBucketAlias,RemoveBucketAlias`.
  The last ten were added on 2026-12-25 with `garage admin-token set --scope=+<calls> garage-ui`, because the owner wants to manage keys in the UI; the token's value
  did not change. Tested with that token on a throwaway key and bucket: every added call but `ImportKey` answered 200, `ListAdminTokens` 403. It can read every key's secret and
  open every bucket, so the login (`garage-admins`) and the localhost-only admin API protect all of them. Garage refuses to delete a bucket that is not empty.
- **S3 key:** its own, read-only on every bucket: the browser lists and downloads, and a delete is refused. The buckets are mostly backups.
- **Endpoints:** `garage.endpoint` `127.0.0.1:3900` with `use_ssl` off, `admin_endpoint` `http://127.0.0.1:3903`, `region` `us-east-1`; `cors.enabled` off.
- **Never set `logging.level: debug`:** it logs the OIDC access token (`internal/routes/routes.go`).
- **Start order:** it exits when Garage's admin API or Pocket ID does not answer at its start. Pocket ID runs in the cluster, which needs the NAS, so the
  unit has to keep retrying (`RestartSec`, `StartLimitIntervalSec = 0`) and start after Garage. The release's NixOS module (`nix/module.nix`: a dynamic user, the settings as
  YAML, secrets as `GARAGE_UI_*` in an environment file, the session key kept in `/var/lib/garage-ui`) evaluates on `nixpkgs-stable`, but has only
  `Restart=on-failure`, which systemd's start limit can end.

Its credentials, made on 2026-12-24:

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
   `docs/backups/restore-from-r2.md` at `36e2cd12` has the commands; the mirror goes to B2 since 2026-12-29): `offsite-sync` runs `rclone sync`, which deletes from R2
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
copy on the NAS. `kopiur` and `cnpg` are also in B2; the two restic buckets have no other copy ([backup](../backup.md)).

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

`nixos/hosts/nas` with the modules in `nixos/modules/nas/`, written on 2026-12-24 (step 45) and deployed since the install that day (step 48). Facts it rests on were read on the
NAS that day by one read-only script, run at the owner's word (`truenas_admin`, exit code 0), and from Prometheus.

| Part | Where | What is particular |
|---|---|---|
| Hardware, disk | `hardware.nix`, `disko.nix` | board ASRock Rack X570D4U-2L2T, Ryzen 5 5600G, UEFI. disko names only the boot NVMe, `nvme-SAMSUNG_MZ1LB1T9HALS-00007_S436NA0N765111`. `drivetemp` is loaded: the chassis fans follow the disks' temperatures |
| Network | `default.nix` | `enp36s0f0` by its MAC address `9c:6b:00:d2:9d:7d`, `10.1.20.12/24` and `10.1.25.21/32`, MTU 9000. Open: 22, 80 and 443; 2049, the exporters, OpenBao's metrics (9201) and comin from the cluster nodes; 179 from the two BGP peers |
| Pools | `zfs.nix` | each dataset is mounted by name at `/mnt/<dataset>` and no pool property changes. `zfs mount -a` is off, a dataset that is not listed is not mounted. A missing pool does not stop the boot; what needs it stays down. Scrub monthly, SMART self-tests weekly (short) and on the 15th (long) |
| NFS | `nfs.nix` | NFSv4 only: Prometheus counted no NFSv3 request in a week (137 million NFSv4) and the cluster mounts with 4.2 |
| BGP | `bgp.nix` | the settings of home-ops `docker/nas/00-frr` |
| OpenBao | `openbao.nix` | user `openbao`, 2003:2003. The API listens on `10.1.25.21:8200`, closed in the firewall; Caddy, the agent and the backup use it. Logs rotate nightly, 90 are kept |
| Garage, garage-ui, zot | `garage.nix`, `garage-ui.nix`, `zot.nix` | as their sections above say |
| RustFS (trait `rustfs`) | `rustfs.nix` | on four XFS SSDs, once the pool `drone`; no consumer uses it yet. Will replace Garage: [design](nas-rustfs.md), [plan](nas-rustfs-plan.md). Each consumer's policy comes from `scripts/rustfs-setup.sh` |
| Fans | `fans.nix`, `hosts/nas/coolercontrol/` | today's settings, on nixpkgs' CoolerControl, which is older than the container. The function type it no longer has is written as what both versions run it as (`Identity`) |

Two things the tests showed:

- **OpenBao's audit path stays `/openbao/audit/audit.log`.** The path is in the Raft data, and OpenBao opens that file before it reads the configuration: with
  another path in the configuration it unsealed and then stopped (`sanity check failed; unable to open`). The unit has the dataset's directory at the old path.
- **The agent does not go through Caddy here.** Caddy's own credentials come from the agent, so it would wait for itself at every boot. It uses `10.1.25.21:8200`, the
  address the AppRole `nas` is bound to. Its services wait for their secrets without a limit (owner, 2026-12-24; `mySystem.openbaoAgent.waitForServer`), where other
  hosts' give up after 5 minutes: after a power cut OpenBao is sealed until dns-01 is back, and nothing on the NAS works without it. A deployment that starts one of them
  while OpenBao is sealed waits too.

The configuration runs in a VM test, `nixos/tests/nas.nix`: pools made with `altroot=/mnt`, OpenBao data written by the release's own binary, and a second machine as
unlocker, cluster node, router, Pocket ID (`nixos/tests/oidc.py` answers RustFS's login) and an rclone S3 server in place of B2. RustFS runs in it on four small XFS disks. CI runs it when something in it changed ([CI](../ci.md)). To run it alone, on a machine with `/dev/kvm`:

```sh
nix build -L path:.#checks.x86_64-linux.nas
```

### Decisions

| Date | Decision |
|---|---|
| 2026-12-24 | Snapshots (owner): `tank/media` 14 daily and 2 monthly; `tank/apps` 24 hourly, 30 daily and 3 monthly; Garage's data and metadata (`drone/garage/data`, `drone/garage/meta`; from task 4 of the [plan](nas-rustfs-plan.md) on `tank/garage/*`) 7 daily |
| 2026-12-24 | `tank/iso` and `tank/homedirs` go (owner): not mounted by NixOS, destroyed at the install |
| 2026-12-24 | `coolercontrol.greyrock.io` stays, behind Caddy like the other names |

### Credentials

Nothing was minted or stored for step 45. Kept, all of them exist:

| Name at the issuer | Issuer | Stored at | Used by |
|---|---|---|---|
| none (random value) | generated, not issued | `kv/hosts/nas/garage#rpc_secret` | Garage |
| zot's three | see [zot](#zot) | `kv/hosts/nas/zot`, `kv/cluster-push/pocket-id-zot` | zot |
| `home-ops-openbao-backups`, limited to that bucket and without `deleteFiles` | Backblaze, B2 application keys | `kv/hosts/nas/backblaze-b2-openbao-backups#access_key_id`, `#secret_access_key`, `#endpoint`, `#region` | OpenBao's nightly snapshot |
| none (age recipient; the private key is only in the owner's 1Password) | generated, not issued | `kv/hosts/nas/openbao-backups-age#public_key` | OpenBao's nightly snapshot |
| token `openbao-snapshot` | OpenBao on `nas` | the file `/mnt/tank/apps/openbao/backup/snapshot-token`, which stays on the dataset | OpenBao's nightly snapshot |
| seal token of the unlocker | OpenBao on `dns-01` | the owner's 1Password, `Unlocker dns-01 - seal token`; at the install `/var/lib/openbao-seal/seal-token`, root, `0400`, no trailing newline | OpenBao's seal |
| `Unseal CA - certificate` (public) | the owner's private CA | the owner's 1Password; at the install `/var/lib/openbao-seal/unseal-ca.crt` | OpenBao's seal, the snapshot job's certificate check |
| password of the web interface (a hash) | none | `/mnt/tank/apps/coolercontrol/config/.passwd`; copied to `/etc/coolercontrol/` at the install, before the daemon is reachable: without it CoolerControl takes its default password | CoolerControl |

Made for the install on 2026-12-24:

| Name at the issuer | Issuer | Stored at | Used by |
|---|---|---|---|
| `caddy - nas` (TXT `_acme-challenge` in the zone `greyrock.io`; made 2026-12-29, replacing Cloudflare's) | deSEC, Token Management | `kv/hosts/nas/desec-caddy#token` | Caddy |
| EAB key for a new ACME account (used by no other host) | Google Trust Services (`gcloud publicca external-account-keys create`) | `kv/hosts/nas/google-trust-services-eab-caddy#kid`, `#hmac` | Caddy |
| garage-ui's three | see [garage-ui](#garage-ui) | `kv/hosts/nas/garage-ui-admin-token`, `kv/hosts/nas/garage-s3-garage-ui`, `kv/cluster-push/pocket-id-garage-ui` | garage-ui |
| a new `secret_id` of the AppRole `nas` (bound to `10.1.25.21/32`, as today) | OpenBao on `nas` | `kv/admin/approle/nas`; at the install `/var/lib/openbao-agent/approle/` | the OpenBao agent |

home-ops' `scripts/openbao/nixos_hosts.yaml` gets the entry `nas` with `cluster-push/pocket-id-zot` and `cluster-push/pocket-id-garage-ui`. No longer read after the
install, so revoked and soft-deleted on 2026-12-24: `kv/hosts/nas/cloudflare-traefik`, `kv/hosts/nas/google-trust-services-eab`, `kv/hosts/nas/technitium-dexd`, `kv/ansible/nas/doco-cd`.

## Risks and order

Written before the install, which is done; reinstalling TrueNAS is no longer a way back (Status).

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

## Install (step 48)

**Done on 2026-12-24, all 18 steps.** What happened is under [Status](#status), and what the run corrected is in the steps below.

The pattern is [Install (step 28)](README.md#install-step-28) and [Install (step 30)](README.md#install-step-30), but from a USB stick instead of kexec, because the
data disks must not be in use while the boot disk is written. All blocks are fish. **Agent** blocks run with tank's key once the owner has started step 48;
**Owner** blocks are the owner's. Three points wait for the owner's word: stopping the services (step 9), wiping the boot disk (step 12) and destroying datasets (step 17).
Everything runs in one sitting from **one** desktop, since `$XDG_RUNTIME_DIR` is in memory and is lost at a reboot or logout.

**What is down**, from step 9 until step 14: OpenBao (nothing new can read a secret; running services keep theirs), S3 and with it backups, WAL archiving and the Nix cache, the registry (nodes
fall back to the upstream registries), NFS with the ten media and download apps and paperless, and CoolerControl. DNS, DHCP, Forgejo and Pocket ID do not run on the NAS. CI in this
repository cannot push to the cache, so merge nothing here meanwhile. dns-02's outage took 4 min 5 s and public-edge's 4 min 15 s; the NAS adds the pool check, the USB
boot and two starts of a server board with 28 data disks. Those were never measured, so expect every alert below; the install records the real time.

**Alerts that fire** (no silences): `TargetDown` for the node, smartctl and OpenBao jobs and `OpenBaoDown` after 10 minutes; `BlackboxProbeFailed` for the NAS's ping, NFS and
`bao.greyrock.io` after 15; `ExternalSecretSyncError` after 5; `OpenBaoSnapshotMissing` and `OpenBaoUnlockerCertExpiring` after 30, because their metrics are gone; and
`KubePodNotReady` or `KubeJobFailed` for what depends on the NAS. Kopiur's stay quiet while it is suspended (step 9).

**When:** not between 03:00 and 09:00 UTC (niks3's clean-up, `offsite-sync`, the secret purge, kopiur's replication, the OpenBao snapshot). dns-01 must stay up throughout: OpenBao
unseals through it, and it reboots itself on odd days at 04:30.

Read 2026-12-24, before the install: one read-only script the owner ran on the NAS, Prometheus, the cluster, and upstream source.

- TrueNAS 27.0.0-RC.1, UEFI, booting from `nvme0n1` (`nvme-SAMSUNG_MZ1LB1T9HALS-00007_S436NA0N765111`, 1.7T), which holds only `boot-pool`. `tank` and `drone` are `ONLINE`, scrubbed
  on 2026-12-23 with 0 errors. The system dataset is on `drone`.
- `/home/truenas_admin` was 164G, all of it `cachy-backup`, the desktop's archives from its migration. They were restored on 2026-12-20, and the agent deleted them on 2026-12-24 at the owner's
  word; 393 KB is left: doco-cd's and OpenBao's credential files, SSH files, shell history.
- Owners: `openbao/data` and `audit` `100:1000`; zot `0:0` except two directories `1000:1000`; CoolerControl `0:0`; Garage `3006:3006`, mode 0700. Nothing in `tank/media` has uid 1000.
  `tank/iso` holds one Fedora IoT ISO, `tank/homedirs` one folder of shell dotfiles.
- The only NFS client is `kerfuffle`. Garage has seven buckets and nine keys. The names `bao`, `s3`, `garage`, `registry` and `coolercontrol` carry dexd's TXT records.
- `main` at `7dff6c7`: the system is `85h22z24…-nixos-system-nas-26.11.20261220.1fbe61b`, in niks3 (narinfo 200); the disko script is not there, so step 5 builds it. That script names
  the boot NVMe and no other disk (read in full). ZFS is 2.4.5; OpenBao, Garage and zot have the versions TrueNAS runs.
- TrueNAS imports its pools with `zpool import -f` at boot (`plugins/pool_/import_pool.py`), so it takes them back after NixOS had them, and restores its settings from a tar with
  `freenas-v1.db`, `pwenc_secret` and the authorized keys (`plugins/config.py`), both at tag `TS-27.0.0-RC.1`.

**Not checked, because only the install can:** that the board boots the stick, that the pools import under nixpkgs' ZFS, what the BMC does with the fans during a restart, and a TrueNAS reinstall.

### Before the day: nothing goes down

1. Agent: the functions every later agent block uses, then home-ops branch `nas-nixos` with three changes. (a) Goes to `main` at once, as its own pull request; (b) and (c) are one pull request that **stays
   open until step 16**, because merging it makes doco-cd delete the running stacks.

   ```fish
   set -x KUBECONFIG ~/src/greyrock-labs/home-ops/kubeconfig
   set -x BAO_ADDR https://bao.greyrock.io
   set D $XDG_RUNTIME_DIR/nas-files
   set W ~/nas-way-back
   function on --argument-names h; command ssh -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key todd@$h.internal.greyrock.io $argv[2..-1]; end
   function tn; command ssh -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key truenas_admin@nas.internal.greyrock.io $argv; end
   function inst; command ssh -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -o UserKnownHostsFile=$XDG_RUNTIME_DIR/nas-installer-hosts -o StrictHostKeyChecking=yes -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key root@10.1.20.12 $argv; end
   function age; mise x age@1.4.0 -- age $argv; end
   function tbao; env BAO_TOKEN=(command cat $XDG_RUNTIME_DIR/bao-claude-code/token) bao $argv; end
   function tech --argument-names host path
       set -l tok (printf %s (tbao kv get -field=password kv/shared/technitium) | curl -sS https://$host.greyrock.io/api/user/login --data-urlencode user=admin --data-urlencode pass@- | jq -r .token)
       curl -sS -H "Authorization: Bearer $tok" "https://$host.greyrock.io/api/$path"
       curl -sS -o /dev/null -H "Authorization: Bearer $tok" https://$host.greyrock.io/api/user/logout
   end
   tn sudo zpool status -x; on dns-01 systemctl is-active openbao
   ```

   `all pools are healthy`; `active`.

   (a) In `kubernetes/apps/auth/pocket-id-operator/instance/`, `pocketidoidcclient-garage-ui.yaml` and `pushsecret-garage-ui.yaml`, and in `kubernetes/apps/network/external-dns/technitium/`,
   `nas-dnsendpoint.yaml`, each listed in its directory's `kustomization.yaml`:

   ```yaml
   apiVersion: pocketid.internal/v1alpha1
   kind: PocketIDOIDCClient
   metadata:
     name: garage-ui
   spec:
     allowedUserGroups:
       - name: garage-admins
     callbackUrls:
       - https://garage.greyrock.io/auth/oidc/callback
     logoutCallbackUrls:
       - https://garage.greyrock.io/login
     launchUrl: https://garage.greyrock.io/
     pkceEnabled: false
     skipConsent: true
   ---
   apiVersion: external-secrets.io/v1alpha1
   kind: PushSecret
   metadata:
     name: garage-ui-oidc-credentials
   spec:
     data:
       - match:
           secretKey: client_id
           remoteRef:
             remoteKey: cluster-push/pocket-id-garage-ui
             property: client_id
       - match:
           secretKey: client_secret
           remoteRef:
             remoteKey: cluster-push/pocket-id-garage-ui
             property: client_secret
     secretStoreRefs:
       - name: openbao
         kind: ClusterSecretStore
     selector:
       secret:
         name: garage-ui-oidc-credentials
   ---
   apiVersion: externaldns.k8s.io/v1alpha1
   kind: DNSEndpoint
   metadata:
     name: nas
     labels:
       dns-scope: internal
   spec:
     endpoints:
       - {dnsName: bao.greyrock.io, recordType: A, targets: [10.1.25.21]}
       - {dnsName: s3.greyrock.io, recordType: A, targets: [10.1.25.21]}
       - {dnsName: garage.greyrock.io, recordType: A, targets: [10.1.25.21]}
       - {dnsName: registry.greyrock.io, recordType: A, targets: [10.1.25.21]}
       - {dnsName: coolercontrol.greyrock.io, recordType: A, targets: [10.1.25.21]}
   ```

   The group `garage-admins`, with the owner as its member, goes to `greyrock-labs/pocket-id-provision` first, in a pull request the owner approves. After both merges:

   ```fish
   flux reconcile source git flux-system -n flux-system
   flux reconcile kustomization pocket-id-provision -n auth; flux reconcile kustomization pocket-id-instance -n auth; flux reconcile kustomization externaldns-technitium -n network
   kubectl -n auth get pocketidoidcclient garage-ui; kubectl -n auth get pushsecret garage-ui-oidc-credentials
   tbao kv get -format=json kv/cluster-push/pocket-id-garage-ui | jq -c '.data.data | map_values(length)'
   ```

   The client is `Ready`, the PushSecret `Synced`, and both fields have a length above 0.

   (b) `scripts/openbao/nixos_hosts.yaml` gets the entry below, `docker/nas` and `ansible/nas` are removed, `scripts/openbao/host_policies.py` is run and its result committed. `git diff origin/main --
   scripts/openbao/policies/` shows only `host-nas.hcl`, with a new header and the added path `cluster-push/pocket-id-garage-ui`.

   ```yaml
   nas:
     - cluster-push/pocket-id-garage-ui
     - cluster-push/pocket-id-zot
   ```

   (c) Every page and rule that names TrueNAS or `docker/nas` (`git grep -il 'truenas\|docker/nas\|ansible/nas'`); `nas.internal.greyrock.io:4243` in `scrapeconfigs/comin.yaml`;
   `silences/nas_memory_usage.yaml` checked against ZFS on NixOS; and an alert on `zfs_scrub_last_end_timestamp_seconds` (older than 40 days) and `zfs_scrub_last_errors` (above 0).

2. Owner: apply the policy from that branch. Until step 16 merges, do not apply policies from home-ops `main`: that would take the grant away again.

   ```fish
   git -C ~/src/greyrock-labs/home-ops fetch origin nas-nixos
   git -C ~/src/greyrock-labs/home-ops worktree add --detach $XDG_RUNTIME_DIR/home-ops-nas FETCH_HEAD
   $XDG_RUNTIME_DIR/home-ops-nas/scripts/openbao/apply.py plan policies
   $XDG_RUNTIME_DIR/home-ops-nas/scripts/openbao/apply.py policies
   git -C ~/src/greyrock-labs/home-ops worktree remove $XDG_RUNTIME_DIR/home-ops-nas
   ```

   The plan shows one change, `host-nas`; the second run ends `policies: applied`. Do not go on otherwise: the agent on the NAS exits when it cannot read a path.

3. The credentials ("Credentials" has the records). Agent, the two on Garage, straight into OpenBao:

   ```fish
   tn sudo docker exec garage /garage admin-token create -q --scope GetClusterHealth,GetClusterStatus,GetClusterStatistics,GetNodeInfo,GetNodeStatistics,ListBuckets,GetBucketInfo,CreateBucket,UpdateBucket,DeleteBucket garage-ui 2>/dev/null | jq -Rn '{token: input}' | tbao kv put -mount=kv hosts/nas/garage-ui-admin-token - >/dev/null
   tn sudo docker exec garage /garage key create garage-ui 2>/dev/null | jq -Rn '[inputs] | {access_key_id: (map(select(startswith("Key ID:")))[0] | sub("^Key ID: *"; "")), secret_access_key: (map(select(startswith("Secret key:")))[0] | sub("^Secret key: *"; ""))}' | tbao kv put -mount=kv hosts/nas/garage-s3-garage-ui - >/dev/null
   for b in claude-sync niks3-cache restic-todds-workstation restic-todds-desktop restic-andys-desktop cnpg kopiur
       tn sudo docker exec garage /garage bucket allow --read --key garage-ui $b >/dev/null 2>&1; or echo "failed: $b"
   end
   tn sudo docker exec garage /garage key info garage-ui 2>/dev/null | string match -r '^R.*'
   for p in garage-ui-admin-token garage-s3-garage-ui; tbao kv get -format=json kv/hosts/nas/$p | jq -c '.data.data | map_values(length)'; end
   ```

   Seven buckets, each with `R` only; lengths `{"token":68}` (measured with a throwaway Garage 2.6.0) and two above 0. No line starts with `failed`.

   Owner: in the Cloudflare dashboard (API Tokens) create the token **`caddy - nas`** with `Zone / DNS / Edit` on the zone `greyrock.io`. The block asks for it without showing it, makes the EAB
   key, and writes the metadata of all four paths:

   ```fish
   function store_caddy
       read -l -s -P 'Token caddy - nas: ' t; and test -n "$t"; or return 1
       printf %s $t | bao kv put -mount=kv hosts/nas/cloudflare-caddy password=- >/dev/null; or return 1
       set -l j (gcloud publicca external-account-keys create --project grey-rock-labs --format=json 2>/dev/null | string collect); or return 1
       set -l e (echo $j | jq -ce '{kid: .keyId, hmac: .b64MacKey} | select(.kid and .hmac)' | string collect); or return 1
       echo $e | bao kv put -mount=kv hosts/nas/google-trust-services-eab-caddy - >/dev/null; or return 1
       bao kv metadata put -mount=kv -custom-metadata="issuer=Cloudflare dashboard, API Tokens" -custom-metadata="name=caddy - nas" -custom-metadata="used_by=nas Caddy ACME DNS challenge (caddy-env)" hosts/nas/cloudflare-caddy; or return 1
       bao kv metadata put -mount=kv -custom-metadata="issuer=Google Trust Services, project grey-rock-labs" -custom-metadata="name=none (EAB keys have no label)" -custom-metadata="used_by=nas Caddy ACME account (caddy-env)" hosts/nas/google-trust-services-eab-caddy; or return 1
       bao kv metadata put -mount=kv -custom-metadata="issuer=Garage on nas" -custom-metadata="name=garage-ui (admin token)" -custom-metadata="used_by=nas garage-ui (garage-ui-env)" hosts/nas/garage-ui-admin-token; or return 1
       bao kv metadata put -mount=kv -custom-metadata="issuer=Garage on nas" -custom-metadata="name=garage-ui (S3 key)" -custom-metadata="used_by=nas garage-ui (garage-ui-env)" hosts/nas/garage-s3-garage-ui
   end
   store_caddy; and echo all stored; or echo 'STOPPED: not complete'
   ```

   `all stored`. After `STOPPED`, fix the cause and run it again; do not go on. Agent: the token works, and neither credential is another host's:

   ```fish
   tbao kv get -field=password kv/hosts/nas/cloudflare-caddy | string replace -r '^(.*)$' 'header = "Authorization: Bearer $1"' | curl -sS -K - 'https://api.cloudflare.com/client/v4/zones?name=greyrock.io' | jq -c '{success, zones: (.result | length)}'
   for h in nas dns-01 dns-02 resolver-01 resolver-02; echo $h (tbao kv get -field=password kv/hosts/$h/cloudflare-caddy | sha256sum | string sub -l 64) (tbao kv get -field=kid kv/hosts/$h/google-trust-services-eab-caddy | sha256sum | string sub -l 64); end | awk '{t[$2]++; e[$3]++} END {print length(t), length(e), NR}'
   ```

   `{"success":true,"zones":1}` and `5 5 5` (no two hosts share a value; only the counts are printed). `kv/cluster-push/pocket-id-garage-ui` keeps the metadata External Secrets writes, which it needs to update the path.

4. Owner: a new `secret_id` for the AppRole `nas`, and the seal's two files from 1Password, into the tree that the installer copies. `op` may ask once per call:

   ```fish
   set D $XDG_RUNTIME_DIR/nas-files
   set A $D/var/lib/openbao-agent/approle
   set S $D/var/lib/openbao-seal
   install -d -m 755 $D $D/var $D/var/lib $D/etc; install -d -m 700 $D/var/lib/openbao-agent $A $S; install -d -m 755 $D/etc/coolercontrol
   bao list -format=json auth/approle/role/nas/secret-id > $XDG_RUNTIME_DIR/nas-old-accessors.json
   bao read -field=role_id auth/approle/role/nas/role-id > $A/role_id
   bao write -f -field=secret_id auth/approle/role/nas/secret-id > $A/secret_id
   jq -n --rawfile r $A/role_id --rawfile s $A/secret_id '{role_id: ($r | rtrimstr("\n")), secret_id: ($s | rtrimstr("\n"))}' | bao kv put -mount=kv admin/approle/nas - >/dev/null
   op document get 'Unlocker dns-01 - seal token' --vault OpenBao | jq -j .auth.client_token > $S/seal-token; and op document get 'Unseal CA - certificate' --vault OpenBao > $S/unseal-ca.crt
   chmod 400 $A/role_id $A/secret_id $S/seal-token $S/unseal-ca.crt
   jq length $XDG_RUNTIME_DIR/nas-old-accessors.json; wc -c $A/* $S/*
   ```

   Agent: CoolerControl's password file, and the seal files compared with those OpenBao uses today:

   ```fish
   tn sudo cat /mnt/tank/apps/coolercontrol/config/.passwd | install -m 600 /dev/stdin $D/etc/coolercontrol/.passwd
   for f in seal-token unseal-ca.crt; test (tn sudo sha256sum /home/truenas_admin/.config/openbao/$f | string sub -l 64) = (sha256sum $D/var/lib/openbao-seal/$f | string sub -l 64); and echo $f match; or echo $f DIFFERS; end
   wc -c $D/etc/coolercontrol/.passwd; find $D -printf '%m %P\n'
   ```

   At least 1 accessor; `seal-token` 26 bytes, `unseal-ca.crt` 583, `.passwd` 97; both files `match`; the files 400 (`.passwd` 600), `approle`, `openbao-agent` and `openbao-seal` 700. Do not go on
   otherwise: without the seal token OpenBao cannot unseal.

5. Agent: build and fetch everything while the cache still answers. Afterwards merge nothing to this repository until step 14 passed.

   ```fish
   mkdir -p ~/nas-install; and cd ~/nas-install
   nix build -o system 'git+https://github.com/greyrock-labs/nix-config#nixosConfigurations.nas.config.system.build.toplevel'
   nix build -o disko 'git+https://github.com/greyrock-labs/nix-config#nixosConfigurations.nas.config.system.build.diskoScript'
   nix build -o nixos-anywhere nixpkgs#nixos-anywhere
   curl -fL -o nixos.iso https://releases.nixos.org/nixos/26.11/nixos-26.11.3468.a70507a5bf7d/nixos-minimal-26.11.3468.a70507a5bf7d-x86_64-linux.iso
   curl -fL -o truenas.iso https://download.sys.truenas.net/TrueNAS-27-RC/27.0.0-RC.1/TrueNAS-27.0.0-RC.1.iso
   echo '0187f41bb375c8afe0d307d71a3e3ba5677f4526a4004a426328949abb706389  nixos.iso
   515a0252e72f1a6c86d603fa4d1661333029fe9a4804d0a7a28d24fe4f63498e  truenas.iso' | string trim | sha256sum -c
   readlink system disko; grep -oE '/dev/disk/by-id/[A-Za-z0-9_.-]+' (readlink -f disko) | sort -u
   ```

   Both ISOs `OK`, and the only disk the script names is `/dev/disk/by-id/nvme-SAMSUNG_MZ1LB1T9HALS-00007_S436NA0N765111`. Do not go on otherwise.

   Owner: write the NixOS stick, with it as the only USB disk in the desktop. The block shows it and asks first:

   ```fish
   set U (lsblk -dnpo NAME,TRAN,TYPE | string match -rg '^(\S+)\s+usb\s+disk')
   if test (count $U) -ne 1
       echo "found "(count $U)" USB disks, need exactly 1"
   else
       lsblk -o NAME,SIZE,MODEL,MOUNTPOINTS $U
       read -P 'Erase this disk? (yes) ' a
       if test "$a" = yes
           sudo dd if=$HOME/nas-install/nixos.iso of=$U bs=4M conv=fsync status=progress; and sudo cmp -n (stat -c %s ~/nas-install/nixos.iso) ~/nas-install/nixos.iso $U; and echo stick ok
       end
   end
   ```

   `stick ok`.

6. Agent: hand the five names from dexd to external-dns, as for dns-01 ([Install (step 23)](README.md#install-step-23), step 4). The A records are not touched, so nothing goes down:

   ```fish
   tn sudo docker stop doco-cd dexd
   function rec --argument-names name; tech dns-01 "zones/records/get?zone=greyrock.io&domain=$name" | jq -r '.response.records[] | select(.type == "TXT") | .rData.characterStringsBase64 | join(",")'; end
   set own (printf %s '"heritage=external-dns,external-dns/owner=main,external-dns/resource=crd/network/nas"' | base64 -w0)
   for n in bao s3 garage registry coolercontrol
       test -n "$(rec k8s.main.a-$n.greyrock.io)"; or tech dns-01 "zones/records/add?zone=greyrock.io&domain=k8s.main.a-$n.greyrock.io&type=TXT&ttl=3600&characterStringsBase64="(string escape --style=url -- $own) | jq -r .status
       tech dns-01 "zones/records/delete?zone=greyrock.io&domain=a-$n.greyrock.io&type=TXT&characterStringsBase64="(string escape --style=url -- (rec a-$n.greyrock.io)) | jq -r .status
   end
   kubectl -n network rollout restart deploy/externaldns-technitium; kubectl -n network rollout status deploy/externaldns-technitium
   for s in 10.1.20.23 10.1.20.25; for n in bao s3 garage registry coolercontrol; echo "$s $n: $(dig +short @$s $n.greyrock.io A) | $(dig +short @$s a-$n.greyrock.io TXT) | $(dig +short @$s k8s.main.a-$n.greyrock.io TXT)"; end; end
   kubectl -n network logs deploy/externaldns-technitium -c external-dns --since 5m | grep -iE 'bao|s3|garage|registry|coolercontrol|error'
   ```

   Every call answers `ok`; on both servers each name is `10.1.25.21` with only the TXT that names `crd/network/nas` (the substitutions are quoted, because fish drops the whole line when an unquoted one is empty); external-dns logs no create, delete or error for them. doco-cd and dexd stay
   stopped for good: nothing in `docker/nas` deploys from here on.

### The day: copies, then the outage

7. Agent: the copy of what is on the boot disk. TrueNAS's settings (with its secret seed) and `/home/truenas_admin` go into two tars in the NAS's memory, are encrypted for the key that also protects the OpenBao snapshots,
   and are kept on the desktop and on dns-01:

   ```fish
   mkdir -p -m 700 $W
   echo 'import os, sqlite3, tarfile
   os.umask(0o77)
   sqlite3.connect("/data/freenas-v1.db").execute("VACUUM INTO ?", ("/run/nas-config.db",))
   t = tarfile.open("/run/nas-config.tar", "w")
   t.add("/run/nas-config.db", "freenas-v1.db"); t.add("/data/pwenc_secret", "pwenc_secret")
   t.add("/home/truenas_admin/.ssh/authorized_keys", "truenas_admin_authorized_keys"); t.close()
   os.remove("/run/nas-config.db")
   t = tarfile.open("/run/nas-home.tar", "w"); t.add("/home/truenas_admin", "truenas_admin"); t.close()' | string trim | tn sudo python3 -
   set R (tbao kv get -field=public_key kv/hosts/nas/openbao-backups-age)
   for f in config home
       tn sudo cat /run/nas-$f.tar | age -r $R -o $W/nas-$f.tar.age
       tn sudo sha256sum /run/nas-$f.tar | string sub -l 64 > $W/$f.sha256
       on dns-01 sudo install -D -m 600 /dev/stdin /root/nas-way-back/nas-$f.tar.age < $W/nas-$f.tar.age
       test (on dns-01 sudo sha256sum /root/nas-way-back/nas-$f.tar.age | string sub -l 64) = (sha256sum $W/nas-$f.tar.age | string sub -l 64); and echo "$f: both copies equal"
   end
   tn 'sudo ls -l /run/nas-config.tar /run/nas-home.tar; sudo rm /run/nas-config.tar /run/nas-home.tar'
   ```

   `both copies equal` twice; `nas-config.tar` is below 10 MB, TrueNAS's limit for an upload. Step 8 proves that they open.

8. The last OpenBao snapshot and its restore check. After this step nobody writes to OpenBao until step 14. Owner, in one block with one `op` call; it also opens the two copies of step 7:

   ```fish
   function age; mise x age@1.4.0 -- age $argv; end
   cd ~/src/greyrock-labs/home-ops
   set nas nas.internal.greyrock.io
   set bucket r2:home-ops-openbao-backups
   set k (op read 'op://OpenBao/OpenBao Backups - age/password' | string collect)
   for f in config home
       test (echo $k | age -d -i - ~/nas-way-back/nas-$f.tar.age | sha256sum | string sub -l 64) = (cat ~/nas-way-back/$f.sha256); and echo "$f opens and matches"; or echo "$f DIFFERS"
   end
   echo $k | age -d -i - ~/nas-way-back/nas-config.tar.age | tar t
   ssh $nas sudo docker exec openbao-backup /backup/backup.sh now
   set object (ssh $nas sudo docker exec openbao-backup rclone lsf $bucket 2>/dev/null | sort | tail -n 1); echo $object
   ssh $nas sudo docker exec openbao-backup rclone cat $bucket/$object 2>/dev/null | age -d -i (echo $k | psub -F) | ssh $nas 'sudo sh -c "umask 077; cat > /run/openbao-restore.snap"'
   set -e k
   ssh $nas sudo bash -s < scripts/openbao/nas-restore-check.sh
   ssh $nas 'sudo sh -c "ls /run/openbao-restore* 2>/dev/null | wc -l"'
   ```

   Both copies `opens and matches`; the listing has `freenas-v1.db`, `pwenc_secret` and `truenas_admin_authorized_keys`; the object's name has today's date and this hour (UTC); the script ends `restore check passed; removing the throwaway
   instance`; the last line is `0`. **Do not go on otherwise.** If the script stops at its first checks, delete `/run/openbao-restore.snap` by hand.

9. **The outage starts; the agent waits for the owner's word here.** Agent: note the state to compare with later, then stop what uses the NAS:

   ```fish
   date -u +%FT%TZ | tee $W/outage-start
   curl -sS https://registry.greyrock.io/v2/_catalog | jq -S . > $W/catalog.json
   tn sudo docker exec garage /garage bucket list 2>/dev/null | sort > $W/buckets.txt
   tn 'sudo docker ps --format "{{.Names}}" | sort' > $W/containers.txt
   flux -n system suspend kustomization kopiur-repository; flux -n system suspend kustomization offsite-sync
   kubectl patch clusterrepository nas --type merge -p '{"spec":{"suspend":true}}'
   kubectl -n system patch repositoryreplication r2 --type merge -p '{"spec":{"suspend":true}}'
   kubectl -n system patch cronjob offsite-sync --type merge -p '{"spec":{"suspend":true}}'
   kubectl -n system scale deploy/nas-kopia-ui --replicas 0
   set apps downloads/radarr downloads/sabnzbd downloads/shelfmark downloads/sonarr media/audiobookshelf media/bindery media/bookboss media/bookorbit media/jellyfin media/plex selfhosted/paperless dev/niks3
   for a in $apps
       set p (string split / $a)
       flux -n $p[1] suspend kustomization $p[2]; flux -n $p[1] suspend helmrelease $p[2]; kubectl -n $p[1] scale deploy/$p[2] --replicas 0
   end
   for a in $apps; set p (string split / $a); kubectl -n $p[1] rollout status deploy/$p[2] --timeout=60s; end
   kubectl get jobs -A -o json | jq -r '.items[] | select((.status.active // 0) > 0) | "\(.metadata.namespace)/\(.metadata.name)"'
   tn 'sudo sh -c "cat /proc/fs/nfsd/clients/*/info 2>/dev/null | grep -c ^address"'
   ```

   All twelve apps are at 0; no kopiur or `offsite-sync` job is listed (repeat the `jobs` line until then); the last line is `0` NFS clients, or `1` when kerfuffle's idle client has not expired yet. The databases keep running: they hold their WAL and archive it afterwards.

10. Agent: stop the containers, OpenBao last, take a snapshot of every dataset that stays, and change the owners:

    ```fish
    echo 'set -eu
    docker stop -t 60 $(docker ps --format "{{.Names}}" | grep -vx openbao)
    docker stop -t 60 openbao
    test -z "$(docker ps -q)"
    zfs snapshot tank/media@before-nixos
    zfs snapshot tank/apps@before-nixos
    zfs snapshot tank/garage/data@before-nixos
    zfs snapshot drone/garage/meta@before-nixos
    echo "zot, uid 1000:"; find /mnt/tank/apps/zot -xdev -uid 1000
    chown -R 2003:2003 /mnt/tank/apps/openbao/data /mnt/tank/apps/openbao/audit
    chown -R 2002:2002 /mnt/tank/apps/zot
    echo "left: $(find /mnt/tank/apps/zot ! -uid 2002 | wc -l) $(find /mnt/tank/apps/openbao/data /mnt/tank/apps/openbao/audit ! -uid 2003 | wc -l) $(find /mnt/tank/apps -xdev -uid 1000 | wc -l)"
    stat -c "%u:%g %n" /mnt/tank/apps/paperless /mnt/tank/apps/openbao/backup/snapshot-token
    ipmitool sdr type Fan' | tn sudo bash -s
    ```

    The two directories with uid 1000 are `/mnt/tank/apps/zot` and `/mnt/tank/apps/zot/data` (if not, note them: the way back needs them); `left: 0 0 0`; paperless `2001:2001`, the token `0:0`; no
    connected fan at 0 RPM (CoolerControl leaves them at 50% when it stops). uid 1000 is now free for `todd`.

11. Owner: put the stick in, then run this and pick the stick in the boot menu, on the KVM (`kvm-nas.internal.greyrock.io`):

    ```fish
    ssh nas.internal.greyrock.io sudo reboot
    ```

    At the installer's prompt, type `passwd` and choose any password (it is gone at the next boot), then `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`, which shows the installer's fingerprint. On the desktop:

    ```fish
    set H $XDG_RUNTIME_DIR/nas-installer-hosts
    ssh-keyscan -t ed25519 10.1.20.12 2>/dev/null > $H; ssh-keygen -lf $H
    read -P 'Same fingerprint as on the console? (yes) ' a
    if test "$a" = yes
        echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINaMMh3f/APgNfSLgM3t88oUjdETyzAS0URimpGno7Hd tank@workstation" | ssh -o ControlMaster=no -o ControlPath=none -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$H nixos@10.1.20.12 'sudo install -d -m 700 /root/.ssh; sudo tee /root/.ssh/authorized_keys'
    else
        rm $H
    end
    ```

    The installer gets `10.1.20.12` from its DHCP reservation. Agent: prove that this ZFS imports both pools, before anything is erased:

    ```fish
    echo 'set -eu
    grep -q VARIANT_ID=.*installer /etc/os-release && echo installer
    readlink -f /dev/disk/by-id/nvme-SAMSUNG_MZ1LB1T9HALS-00007_S436NA0N765111
    for p in tank drone; do zpool import -N -f -o cachefile=none $p; done
    zpool status -x; zpool list -o name,size,health
    zfs list -t snapshot -o name | grep before-nixos
    zpool export tank; zpool export drone
    echo "imported now: $(zpool list -H | wc -l)"' | inst bash -s
    ```

    `installer`; the NVMe exists; `all pools are healthy`; `tank` 306T and `drone` 2.89T `ONLINE`; four snapshots; `imported now: 0`. **Do not go on otherwise**: the boot disk is still TrueNAS's (way back A).

12. **Erases the boot disk; the agent waits for the owner's word here.** nixos-anywhere always turns the host key check off and no option of its own turns it on again (`ssh` takes the first value), so its connections run
    inside one that does check the key the owner compared. Agent:

    ```fish
    cd ~/nas-install
    set P $XDG_RUNTIME_DIR/nas-proxy
    echo "#!/usr/bin/env bash
    exec ssh -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$XDG_RUNTIME_DIR/nas-installer-hosts -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key -W 127.0.0.1:22 root@10.1.20.12" | string trim > $P; chmod 700 $P
    ./nixos-anywhere/bin/nixos-anywhere --store-paths (readlink -f disko) (readlink -f system) --target-host root@10.1.20.12 -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key --phases disko,install --extra-files $D --ssh-option ControlMaster=no --ssh-option ControlPath=none --ssh-option IdentityAgent=none --ssh-option IdentitiesOnly=yes --ssh-option ProxyCommand=$P
    ```

    It ends `installation finished!`. `kexec` and `reboot` are left out of `--phases` on purpose. Then check the files and start NixOS; the owner pulls the stick out while the machine restarts:

    ```fish
    echo 'cd /mnt; find etc/coolercontrol var/lib/openbao-seal var/lib/openbao-agent -printf "%M %u %s %p\n"; lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS /dev/nvme0n1; readlink /mnt/nix/var/nix/profiles/system-1-link; zpool list -H | wc -l' | inst bash -s
    readlink -f system
    inst 'umount -R /mnt; reboot'
    ```

    The files have the sizes of step 4, owner root, mode 0400 (`.passwd` 0600); the disk has a 1G vfat and an ext4 partition; the installed system is the one built in step 5; `0` pools imported.

13. Agent, once `ssh` answers (the host key is new):

    ```fish
    ssh-keygen -R nas.internal.greyrock.io
    function nas; command ssh -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -i $XDG_RUNTIME_DIR/bao-claude-code/tank_key todd@nas.internal.greyrock.io $argv; end
    echo 'systemctl --failed --no-pager; systemctl list-jobs --no-pager
    zpool status -x; findmnt -t zfs -o TARGET,SOURCE; id todd
    curl -s http://10.1.25.21:8200/v1/sys/seal-status | jq -c "{sealed,type,version}"
    systemctl is-active openbao openbao-agent-host caddy garage garage-ui zot nfs-server frr coolercontrold sanoid.timer openbao-backup.timer smartd comin prometheus-node-exporter prometheus-smartctl-exporter
    sudo ls -l /run/secrets; ip -br a show enp36s0f0' | string trim | nas bash -s
    ```

    No failed unit; four mounts, `/mnt/tank/media`, `/mnt/tank/apps`, `/mnt/tank/garage/data` and `/mnt/drone/garage/meta`; `todd` is uid 1000; `{"sealed":false,"type":"transit","version":"2.7.4"}`; seven secrets; every unit `active`. garage-ui
    may restart until Garage and Pocket ID answer, and Caddy's names fail until its first certificate is there (`journalctl -u caddy`).

14. The checks. Agent:

    ```fish
    for u in https://bao.greyrock.io/v1/sys/health https://s3.greyrock.io/ https://garage.greyrock.io/ https://registry.greyrock.io/v2/ https://coolercontrol.greyrock.io/; echo $u (curl -sS -o /dev/null -m 15 -w '%{http_code}' $u); end
    echo | openssl s_client -connect bao.greyrock.io:443 -servername bao.greyrock.io 2>/dev/null | openssl x509 -noout -issuer -subject -enddate
    curl -sS https://registry.greyrock.io/v2/_catalog | jq -S . | diff $W/catalog.json - ; and echo registry same
    nas sudo garage bucket list 2>/dev/null | sort | diff $W/buckets.txt - ; and echo buckets same
    nas 'sudo vtysh -c "show bgp summary"; ping -c 3 -M do -s 8972 10.1.20.10; sudo journalctl -u openbao-agent-host -n 5 --no-pager'
    echo 'for n in 1 3 4 5 6; do echo "fan $n: $(sudo fan rpm $n) rpm $(sudo fan duty $n)%"; done; sudo journalctl -u coolercontrold -u cc-plugin-custom-device -p warning --no-pager | tail -n 20
    for d in /sys/class/hwmon/hwmon*; do if [ "$(cat $d/name)" = drivetemp ]; then echo $(($(cat $d/temp1_input) / 1000)); fi; done | sort -n | uniq -c' | string trim | nas bash -s
    nas 'sudo systemctl start openbao-backup; systemctl show openbao-backup -p Result; sudo systemctl start sanoid; zfs list -Ht snapshot -o name | grep -c autosnap; curl -s http://10.1.20.12:9100/metrics | grep -E "^(zfs_scrub_last|openbao_snapshot_last)"'
    nas 'sudo smartctl --scan | wc -l; sudo comin status | head -n 12'
    tbao kv get -format=json kv/hosts/nas/garage | jq -r .data.metadata.version
    ```

    - Codes 200, 403 (Garage refuses an unsigned request), 200, 200 and 200. The certificate is `*.greyrock.io` from Google Trust Services. `registry same`, `buckets same`.
    - Both BGP sessions, to `10.1.20.1` and `10.255.0.1`, show a prefix count and not a state such as `Active`. The large ping gets three answers: jumbo frames work.
    - No fan at 0 rpm; 24 hard disk temperatures or more, none above 50 °C (TrueNAS had them at 37 to 49 °C, so the 45 °C first written here was wrong); no CoolerControl warning about a missing sensor (one about the Nuvoton chip without a driver is expected: the fans go through the BMC).
      todd's login shell is fish, so a script with bash syntax goes through `bash -s`. Watch the temperatures for half an hour in Grafana.
    - The backup's `Result=success` with a new timestamp; at least one snapshot of each dataset; a scrub line for both pools.

    Owner: log in at `https://garage.greyrock.io` (it lists seven buckets), `https://registry.greyrock.io` (Pocket ID) and `https://coolercontrol.greyrock.io` (today's password; the default one must be refused).

15. Agent: start the consumers again, S3 first:

    ```fish
    kubectl patch clusterrepository nas --type merge -p '{"spec":{"suspend":false}}'
    kubectl -n system patch repositoryreplication r2 --type merge -p '{"spec":{"suspend":false}}'
    kubectl -n system patch cronjob offsite-sync --type merge -p '{"spec":{"suspend":false}}'
    kubectl -n system scale deploy/nas-kopia-ui --replicas 1
    flux -n system resume kustomization kopiur-repository; flux -n system resume kustomization offsite-sync
    for a in $apps
        set p (string split / $a)
        flux -n $p[1] resume helmrelease $p[2]; flux -n $p[1] resume kustomization $p[2]; kubectl -n $p[1] scale deploy/$p[2] --replicas 1
    end
    for a in $apps; set p (string split / $a); kubectl -n $p[1] rollout status deploy/$p[2] --timeout=120s; end
    kubectl -n selfhosted exec deploy/paperless -c app -- s6-setuidgid paperless sh -c 'f=/data/nas/incoming/.rwtest; echo hello > $f && ls -ln $f && cat $f && rm $f && echo rw ok'
    kubectl -n media exec deploy/jellyfin -- grep -c ' nfs4 ' /proc/mounts
    kubectl get clusterrepository nas; kubectl get externalsecret -A --no-headers | grep -vc 'True'
    kubectl get cluster.postgresql.cnpg.io -A -o json | jq -r '.items[] | "\(.metadata.name) \([.status.conditions[]? | select(.type == "ContinuousArchiving").status][0])"'
    date -u +%FT%TZ | tee $W/outage-end
    ```

    Every app runs (the seven that home-ops scales by NFS, `zeroscaler`, only follow it again after this scale to 1); `rw ok` with owner `2001 2001`; jellyfin has at least 1 NFS mount; the repository is `Ready`; `0` ExternalSecrets that are not ready (they retry by themselves, so repeat this for some minutes); archiving `True` in every cluster. Then: `claude-sync pull` on a desktop, `sudo restic-home snapshots`, `nix path-info --store https://niks3.greyrock.io` on the path of `~/nas-install/system`, one new kopiur snapshot
    succeeded within the hour, and no alert left in Prometheus but `Watchdog` and `InfoInhibitor`.

### Afterwards

16. Agent: merge the home-ops pull request of step 1 (b) and (c) once CI is green. Then `up{instance="nas.internal.greyrock.io:4243"}` is 1, and owner: `scripts/openbao/apply.py plan policies` from `main` shows no change.

17. Cleanup, in the same session ([Cleanup checklist](README.md#cleanup-checklist-every-host)). Owner: destroy the old `secret_id`s and revoke Traefik's token (Cloudflare dashboard, API Tokens: the one Traefik on the NAS used; its
    path records no name, so the agent's check below is what proves it was the right one):

    ```fish
    for a in (jq -r '.[]' $XDG_RUNTIME_DIR/nas-old-accessors.json); bao write auth/approle/role/nas/secret-id-accessor/destroy secret_id_accessor=$a; end
    bao list -format=json auth/approle/role/nas/secret-id | jq length
    ```

    `1`, the NixOS host's. Agent:

    ```fish
    nas 'sudo systemctl restart openbao-agent-host; sleep 5; sudo journalctl -u openbao-agent-host -n 20 --no-pager | grep -c "authentication successful"'
    tbao kv get -field=password kv/hosts/nas/cloudflare-traefik | string replace -r '^(.*)$' 'header = "Authorization: Bearer $1"' | curl -sS -K - 'https://api.cloudflare.com/client/v4/zones?name=greyrock.io' | jq -c .success
    set s (tech dns-01 admin/sessions/list | jq -r '.response.sessions[] | select(.tokenName == "dexd-nas") | .partialToken')
    test (count $s) -eq 1; and tech dns-01 "admin/sessions/delete?partialToken=$s" | jq -r .status
    ```

    `1`; `false`; `ok`. Only then soft-delete the four paths nothing reads any more, and check the host again (step 13's block):

    ```fish
    for p in hosts/nas/cloudflare-traefik hosts/nas/google-trust-services-eab hosts/nas/technitium-dexd ansible/nas/doco-cd; tbao kv delete kv/$p; end
    rm -r $D $XDG_RUNTIME_DIR/nas-old-accessors.json $XDG_RUNTIME_DIR/nas-proxy $XDG_RUNTIME_DIR/nas-installer-hosts
    ```

    The owner also removes the webhook to the NAS's doco-cd from the home-ops repository, if there is one. The Technitium user `dexd` has no token left then and goes too.

    **After the owner's word**, `tank/iso` and `tank/homedirs` (looked at again first):

    ```fish
    nas 'sudo zfs list -r -t all tank/iso tank/homedirs'
    nas 'sudo zfs destroy tank/iso; sudo zfs destroy tank/homedirs'
    ```

18. Once the owner calls the move settled, which ends the way back:

    ```fish
    echo 'sudo zfs destroy -r drone/ix-apps; sudo zfs destroy -r drone/.system; for d in tank/media tank/apps tank/garage/data drone/garage/meta; do sudo zfs destroy $d@before-nixos; done; zfs list -t all | grep -E "ix-apps|system|before-nixos"' | nas bash -s
    on dns-01 sudo rm -r /root/nas-way-back
    rm -r ~/nas-way-back ~/nas-install
    ```

    The `grep` prints nothing. Never run `zpool upgrade` before this step.

### The way back to TrueNAS

**Ended on 2026-12-24 (step 18).** What this section uses (the snapshots, Docker's data, the TrueNAS settings and ISO) is destroyed; it is kept as the record of the plan.

| Where it stopped | What to do |
|---|---|
| Steps 1 to 8 | Nothing is down. If step 6 ran, `sudo docker start doco-cd`, and stop `dexd` again if doco-cd brings it back: external-dns keeps the five names |
| Step 9 | Run step 15 |
| **A.** Steps 10 and 11, before the disk is erased | Pull the stick out and restart: TrueNAS starts from its own disk and imports both pools. Then the block below and step 15 |
| **B.** Step 12 or later | Write `~/nas-install/truenas.iso` to the stick (step 5's block with that file), and install it on the NVMe `S436NA0N765111` **only**. Decrypt the settings (below) and upload them in the web interface (System, General, Manage Configuration, Upload File); TrueNAS restarts with its users, shares, addresses and pools. Then the block below, home-ops' `ansible/nas/playbook.yaml` for the files in `/home/truenas_admin`, and step 15 |

On NixOS, first run `nas 'sudo systemctl stop zot garage openbao nfs-server; sudo zpool export tank; sudo zpool export drone'` if it still answers; TrueNAS imports with `-f`, so it also works without. What was written on NixOS stays: the same versions
wrote it. Return to `@before-nixos` only if data is damaged, because `zfs rollback` loses everything since. Do step 17 only when step 14 passed: before that, everything TrueNAS needs still exists.

Owner, for B: the two copies, decrypted into memory (`nas-home.tar` has the files of `/home/truenas_admin`):

```fish
function age; mise x age@1.4.0 -- age $argv; end
set k (op read 'op://OpenBao/OpenBao Backups - age/password' | string collect)
for f in config home; echo $k | age -d -i - -o $XDG_RUNTIME_DIR/nas-$f.tar ~/nas-way-back/nas-$f.tar.age; end
set -e k
```

Agent, on TrueNAS (A and B), the owners as they were, then the containers; `containers.txt` is from step 9, without doco-cd and dexd; in B the Docker data is still on `drone`, so the containers are there too:

```fish
echo 'set -eu
chown -R 100:1000 /mnt/tank/apps/openbao/data /mnt/tank/apps/openbao/audit
chown -R 0:0 /mnt/tank/apps/zot
chown 1000:1000 /mnt/tank/apps/zot /mnt/tank/apps/zot/data' | tn sudo bash -s
tn sudo docker start (cat $W/containers.txt)
```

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
  - Admin token scopes on that Garage: one with `GetKeyInfo` got another key's secret; the first list, without the ten calls added on 2026-12-25, gets 403 for keys and grants. The token was not in garage-ui's log.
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
- [x] Install runbook in this page (step 47): [Install (step 48)](#install-step-48). 2026-12-24, checked without touching the services it stops:
  - every fish block passes `fish -n`, every script piped to a host `bash -n` or Python's `compile`;
  - against a throwaway Garage 2.6.0: the commands that make garage-ui's token and key, and the filters that store them (lengths 68, 26 and 64). With `age` 1.4.0 and a post-quantum key: decrypting with
    the key from standard input and from a pipe. Python's `VACUUM INTO` as TrueNAS's own export does it;
  - nixos-anywhere's connection inside a checked one, tried on dns-01: it connects with the right host key and is refused with a wrong one;
  - live and read-only: the Caddy tokens' check on the zone (Cloudflare's `tokens/verify` refuses the present ones although they work, so the runbook does not use it), the credential comparison, the
    answers of step 14's addresses on TrueNAS, the ExternalSecret, archiving and NFS checks;
  - not run, because each changes something: every other command. "Not checked" in the runbook lists what only the install can show.
- [x] OpenBao Raft snapshot taken again right before the install, and its restore checked the same way, 2026-12-24: `nas-20261224T162342Z.snap.age` (239656 bytes); the owner's
  `nas-restore-check.sh` ended with `restore check passed`.
- [x] Installed on the boot NVMe (step 48), 2026-12-24, by the runbook with nixos-anywhere from a USB stick. **The outage took 19 min 47 s**, 16:25:42Z (step 9) to 16:45:29Z (step 15).
  - System `85h22z24…-nixos-system-nas-26.11.20261220.1fbe61b`; `installation finished!`; restart at 16:37:45Z, SSH answered at 16:39:26Z.
  - Step 13: `systemctl --failed` lists nothing; `zpool status -x`: `all pools are healthy`; the four datasets under `/mnt` and no other; `todd` is uid 1000; `sys/seal-status` is `sealed false`, `transit`, `2.7.4`
    without a hand; the 15 units `active`; seven secrets.
  - Step 14: the five names answer 200, 403, 200, 200 and 200; the registry's catalogue and `garage bucket list` are the same as before the install (`diff`); `openbao-backup` ended with `Result=success` and its object is in R2;
    sanoid made snapshots of each dataset. The owner logged in to garage-ui (seven buckets), zot and CoolerControl with the password of before; CoolerControl's default password gets 401.
  - Step 15: the twelve apps, kopiur and `offsite-sync` run again; paperless wrote, read and deleted a file as 2001:2001; jellyfin has its NFS 4 mount; `ClusterRepository/nas` is `Ready`; every CloudNativePG cluster archives (`True`,
    and a new WAL file of `forgejo-postgres` and `niks3-postgres` was archived after a switch); four ExternalSecrets had to be asked to sync again, then all were ready; `claude-sync pull`, `sudo restic-home snapshots` and
    `nix path-info --store https://niks3.greyrock.io` work; new kopiur snapshots `Succeeded`; only `Watchdog` and `InfoInhibitor` fire.
- [x] On the pools, in the same session, 2026-12-24:
  - [x] `/mnt/tank/apps/openbao/data` and `audit` are `2003:2003`, `backup/` is root's (`stat`);
  - [x] the seal's two files, the AppRole's two and CoolerControl's `.passwd` placed by the installer, root, 0400 (`.passwd` 0600);
  - [x] `tank/iso` (one Fedora IoT ISO) and `tank/homedirs` (one folder of shell dotfiles) listed once more, no snapshot or clone, and destroyed at the owner's word.
- [x] The way back ended (runbook step 18, step 49), 2026-12-24 at 17:17Z, at the owner's word, half an hour after the outage and so before the first night on NixOS:
  - before: no failed units, `all pools are healthy`, `sealed false`, only `Watchdog` firing. `openbao-backup` had succeeded twice on NixOS (16:40Z and 17:03Z), both started by hand; its timer had not
    fired yet (first run 2026-12-25 08:45Z). No kopiur snapshot had failed since 2026-12-09;
  - looked at first, through read-only mounts: `drone/ix-apps` (3.23G) held Docker's images and containers, the app catalogue, doco-cd's data and Traefik's `acme`, and the applications' named volumes were empty;
    `drone/.system` (2.67G) held a 2.2G update image, 502M of netdata, 114 configuration backups and Samba's and NFS's state. Nothing was mounted, cloned or held;
  - destroyed: both datasets, and `@before-nixos` of `tank/media`, `tank/apps`, `tank/garage/data` and `drone/garage/meta` (`zfs destroy`, each exit code 0); then
    `zfs list -t all | grep -E "ix-apps|system|before-nixos"` prints nothing. `drone` went from 9.76G to 1.64G allocated;
  - removed: `~/nas-install` (4.2G) and `~/nas-way-back` (1.1M) on `todds-workstation`, `/root/nas-way-back` (1008K) on dns-01, which has no failed units;
  - after: no failed units, both pools healthy, `sealed false`, the ten services checked `active`, the five names answer 200, 403, 200, 200 and 200, every ExternalSecret is ready, `ClusterRepository/nas` is `Ready`,
    only `Watchdog` fires. `zpool upgrade` was not run.
- [x] Checked on the machine, because no test could, 2026-12-24: the certificate `*.greyrock.io` from Google Trust Services (`openssl s_client`); the five fans at 800 to 1600 rpm through the BMC, 28 disk temperatures at 33 to 49 °C, as
  under TrueNAS, over 20 minutes; MTU 9000 with `ping -M do -s 8972` to `kerfuffle`, `k8s-02` and `k8s-03`; both BGP sessions up (`10.1.20.1` sends 0 prefixes, `10.255.0.1` sends 4, both get 5).
  home-ops alerts `ZfsScrubOverdue` and `ZfsScrubErrors` are loaded (`health ok`), and both pools report 0 errors.
- [x] Uid 1000 freed for `todd` ("Users and groups"; owner, 2026-12-23):
  - [x] paperless moved to 2001:2001 on both sides, 2026-12-24, on TrueNAS at the owner's word: its folder held only the empty `incoming`; user and group `paperless` (2001), `chown -R 2001:2001`, and the
    export `anonuid=2001,anongid=2001` (`/etc/exports`). home-ops #1946 set `USERMAP_UID` and `USERMAP_GID` `"2001"` and kopiur's mover for its volume to 2001. Checked: `id paperless` in the container is
    2001:2001, everything it wrote in its volume belongs to 2001, and as that user a file in `incoming` was written (owner 2001:2001), read and deleted;
  - [x] a kopiur snapshot of paperless by the new mover, started by hand on 2026-12-24: `Succeeded` (then deleted);
  - [x] zot's data `chown`ed to 2002:2002 ("zot"), 2026-12-24; `find /mnt/tank/apps -xdev -uid 1000` on NixOS finds nothing. `tank/media` had nothing with uid 1000 (`find`, 2026-12-24), and Garage's
    data belongs to 3006 in directories no one else can enter.
- [x] `s3d`'s on-disk layout read: plain object files under `/mnt/<pool>/s3/<b>/s3data/`, one dataset
  per bucket, six buckets on `drone` and `tank` (`ls`, `find` and `/etc/truenas_s3/buckets.conf` on the NAS, 2026-12-21).
- [x] home-ops `docker/nas`, `ansible/nas` and the docs that name TrueNAS updated, 2026-12-24 (home-ops #1947 before the install, #1948 after). `docs/nas/README.md` there replaces `docker/nas/README.md`;
  `up{instance="nas.internal.greyrock.io:4243"}` is 1; `scripts/openbao/apply.py plan policies` shows no change. The restore drill script was rewritten without Docker and tested against
  throwaway OpenBao instances; it has not run on the NAS under NixOS yet, so the next drill is its first run there.
- [x] Cleaned up in the same session, 2026-12-24 ([servers](README.md#how-this-work-runs), [Cleanup checklist](README.md#cleanup-checklist-every-host)):
  - revoked first: Traefik's Cloudflare token by the owner (its API answers `false`, Caddy's own `true`), the Technitium token `dexd-nas` and then the user `dexd` (`ok`; neither DNS server lists them), and the old
    `secret_id` of the AppRole `nas` by the owner (one is left; the agent logged `authentication successful` after a restart);
  - then soft-deleted: `kv/hosts/nas/cloudflare-traefik`, `google-trust-services-eab`, `technitium-dexd` and `kv/ansible/nas/doco-cd`. Afterwards step 13's checks, the five names, a run of `openbao-backup` and every ExternalSecret were good;
  - kept, because NixOS reads them: `cloudflare-r2-openbao-backups`, `openbao-backups-age`, `zot`, `garage` and the new ones ("Credentials");
  - home-ops had no webhook to the NAS's doco-cd (owner).
- [x] claude-sync removed, 2026-12-27 (owner: it does not work with the Claude desktop app; nix-config #263). First checked by decrypting all 1543 files of the bucket and comparing them with both
  desktops: nothing existed only in the bucket. Then:
  - bucket `claude-sync` emptied (1544 objects, each `204`) and deleted, keys `claude-sync-todds-desktop` and `claude-sync-todds-workstation` deleted; `garage bucket list` and `garage key list` show
    neither, `garage status` lists the node as healthy;
  - `kv/workstation/claude-sync-age` (all four versions) and `kv/workstation/garage-s3-claude-sync-<hostname>` of both desktops soft-deleted, after both ran the merge commit (`comin_deployment_info`),
    whose `home-secrets-sync` no longer reads them;
  - the mise tool, `~/.claude-sync` and the hooks in `~/.claude/settings.json` are gone from both. The entries above and "Moving the buckets" name the bucket as it was.
