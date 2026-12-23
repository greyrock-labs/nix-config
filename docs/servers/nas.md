# NAS: from TrueNAS SCALE to NixOS

A separate item of the [servers plan](README.md): replacing TrueNAS SCALE on `nas` with NixOS from
this flake. It is planned apart from the other hosts because the NAS holds the data (two ZFS pools),
the S3 service the backups and caches use, and the OpenBao every other machine reads its secrets
from. Keep the status below true.

Last updated: 2026-12-23.

## What the NAS does today

Read from home-ops on 2026-12-21: `docker/nas/README.md`, `docs/backups/README.md`,
`docs/nas/drive-inventory.md` and the cluster manifests.

- **Hardware:** Supermicro SC846, 24 front bays. `10.1.20.12`, VLAN 20.
- **Pools:**
  - `tank`: 2x 12-wide raidz2, all 24 front bays. Media and documents; NFS to the cluster.
  - `drone`: 4x Intel SSD raidz1 on an internal enclosure. Holds most S3 buckets (`/mnt/drone/s3/`).
  - `boot-pool`: one NVMe, TrueNAS's own. Replaced by the NixOS install.
- **NFS** to the cluster: `/mnt/tank/media` (ten mounts) and `/mnt/tank/apps/paperless`, server
  `nas.internal.greyrock.io`.
- **S3** (`s3.greyrock.io`): TrueNAS's built-in S3 service (unit `truenas_s3`, binary `s3d`) on
  `10.1.20.12:9000`, published through Traefik. Buckets and users:
  - `kopiur`: cluster app backups (kopiur), mirrored to R2.
  - `cnpg`: CloudNativePG backups, mirrored to R2 by `offsite-sync`.
  - `niks3-cache`: this flake's binary cache; not mirrored, rebuildable.
  - `claude-sync`: the desktops' Claude settings sync.
  - `restic-todds-desktop`, `restic-todds-workstation`: each desktop's `/home` backup
    ([backup](../backup.md)), on `tank` (`/mnt/tank/s3/`).
- **doco-cd stacks** (`docker/nas/`):
  - `00-frr`: BGP announcement of `10.1.25.21/32` (Traefik's address) to `office-gw` and `office-crs309`.
  - `01-dexd`: Docker labels to Technitium records.
  - `02-traefik`: reverse proxy for `*.greyrock.io` on this host, including TrueNAS-run services.
  - `03-exporters`: node-exporter and smartctl-exporter.
  - `05-coolercontrol`: fan control.
  - `06-zot`: the container registry `registry.greyrock.io`.
  - `07-openbao`: OpenBao `bao.greyrock.io`, unsealed through dns-01's unlocker (transit seal), with a
    nightly snapshot to R2.
- **Configured in the TrueNAS UI, not in any repository:** datasets and their properties, shares,
  users and groups, snapshot and replication tasks, scrubs, SMART tests, the S3 service and its
  credentials, alerts. These have to be inventoried before anything is written (Status).

## Replacements

Checked 2026-12-21 against this flake's locked nixpkgs.

| Today | NixOS | Notes |
|---|---|---|
| ZFS pools `tank`, `drone` | `boot.supportedFilesystems = [ "zfs" ]`, `boot.zfs.extraPools`, `networking.hostId` | imported as they are; no `zpool upgrade` until the move is settled, so TrueNAS can still import them |
| Snapshot tasks | `services.sanoid` | retention copied from the TrueNAS tasks |
| Replication tasks (if any) | `services.syncoid` | |
| Scrubs, SMART tests | `services.zfs.autoScrub`, `services.smartd` | |
| NFS exports | `services.nfs.server` | same paths; UIDs and GIDs must match what the cluster writes |
| S3 service | `services.garage`, with garage-ui | Garage replaces it on TrueNAS first, in Docker; NixOS takes over its data. See "S3" below |
| FRR | `services.frr` | same BGP session and announcement |
| Traefik | `services.traefik` | TrueNAS-run services in its file provider go away |
| dexd | not run | its names become a DNSEndpoint in home-ops, as the resolvers' did ([servers](README.md#decisions)) |
| node-exporter, smartctl-exporter | `services.prometheus.exporters.node`, `.smartctl` | add a ZFS exporter or node-exporter's ZFS collector |
| CoolerControl | `programs.coolercontrol` | |
| zot | not in nixpkgs | package it (Go) or run its image with `virtualisation.oci-containers` |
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
`/mnt/drone/apps/garage/meta`; whether it is still there is for the inventory. The new Garage starts empty, not on it.

#### Garage's setup

One node, replication factor 1. Chosen so that NixOS can take it over unchanged:

- **Version:** the container's tag is never newer than `garage_2` in this flake's locked nixpkgs, and Renovate does
  not raise it past that before the install, so that NixOS never starts an older Garage on newer data.
- **Datasets:** metadata on the SSD pool (`drone/garage/meta`), data on `tank` (`tank/garage/data`), where the largest
  buckets already live; Garage places data per node, not per bucket. The owner creates them.
- **User:** a fixed UID and GID, which the NixOS host gives its `garage` user too. The old stack ran as `3000:4000`.
- **Metadata engine:** `db_engine = "sqlite"`, not the old stack's LMDB. Garage's documentation says LMDB is prone to
  corruption after an unclean shutdown, and that such a database is generally not recoverable; with one node there is
  no replica to rebuild it from
  ([configuration](https://garagehq.deuxfleurs.fr/documentation/reference-manual/configuration/),
  [known issues](https://garagehq.deuxfleurs.fr/documentation/reference-manual/known-issues/)).
- **Metadata snapshots:** `metadata_auto_snapshot_interval` is set. The same known-issues page says a filesystem
  snapshot of the metadata directory may be inconsistent, so the ZFS snapshots are not the only copy.
- **Name:** `garage.greyrock.io` for the S3 API, through Traefik, and it stays after the move. `s3.greyrock.io` keeps
  pointing at `s3d` until its last consumer has left, then goes.
- **Keys:** one per consumer, each at its own new OpenBao path, recorded as the owner's rules say. `offsite-sync`
  shares CloudNativePG's key today (`kv/cluster/truenas-s3-cnpg`); on Garage it gets its own, read-only.
- **garage-ui** is not needed for the move and comes later. It needs Garage 2.1.0 or later (its README). Login through
  Pocket ID (OIDC), not the Garage admin token. Give it its own S3 key (`s3_access_key` / `s3_secret_key`): without one
  it reads key secrets through the admin API, and an admin token allowed to do that can read every key's secret
  (README). Its repository has a `flake.nix` and a `nix/` directory; whether they provide a package is not checked yet.
  If not, package it in `pkgs/` (Go backend, Node frontend) or run its image with `virtualisation.oci-containers`.

Not yet tested against Garage: niks3, restic and claude-sync.

#### Moving the buckets

Sizes read on the NAS on 2026-12-21; one dataset per bucket:

| Bucket | Dataset | Size |
|---|---|---|
| `kopiur` | `drone/s3/kopiur` | 51G |
| `niks3-cache` | `drone/s3/niks3-cache` | 14G |
| `cnpg` | `drone/s3/cnpg` | 7.3G |
| `claude-sync` | `drone/s3/claude-sync` | 365M |
| `restic-todds-desktop` | `tank/s3/restic-todds-desktop` | 162G |
| `restic-todds-workstation` | `tank/s3/restic-todds-workstation` | 5.6G |

Free space (`zfs list -o name,avail`, 2026-12-21): `tank` 171T, `drone` 1.96T, so a second copy of all 240G fits.

Both services run, so the data moves over S3 with rclone, from `s3d` to Garage. One bucket at a time, the least
critical first: `claude-sync`, `niks3-cache`, `restic-todds-workstation`, `restic-todds-desktop`, `cnpg`, `kopiur`.
For each:

1. Check that the Garage bucket is empty (`rclone lsf garage:<b>` prints nothing) and that the consumer's key has no
   permission on it yet: only the key rclone copies with can write there until step 4. Then copy while the consumer
   keeps running: `rclone copy s3d:<b> garage:<b>`.
2. Stop the consumer's writes. For `cnpg` and `kopiur`, first suspend the R2 mirror as well (home-ops
   `docs/backups/restore-from-r2.md` has the commands): `offsite-sync` runs `rclone sync`, which deletes from R2
   what its source does not have, so it must never read a partly filled bucket.
3. Final pass, only while the consumer has never written to Garage: `rclone sync --dry-run s3d:<b> garage:<b>` first,
   whose deletions may only be objects the consumer deleted from `s3d` since step 1, then the same without `--dry-run`,
   then `rclone check s3d:<b> garage:<b>`: 0 differences. Once the consumer has written to Garage, `s3d` is the older
   copy and this direction is never synced again.
4. Give the consumer's new key access to the bucket, point the consumer at `garage.greyrock.io`, start it, and check that it reads and writes: a
   claude-sync pull and push; a Nix substitute from niks3 and an upload from CI; a restic backup and `restic check` from
   the desktop; a CloudNativePG backup, WAL archiving and `offsite-sync`; a kopiur snapshot, a restore and the
   replication to R2.
5. If it fails, stop the consumer again and bring what it wrote back before pointing it at `s3.greyrock.io`:
   `rclone copy garage:<b> s3d:<b>`, then `rclone check --one-way garage:<b> s3d:<b>`: 0 differences. Without that the old
   bucket lacks everything since step 3 (WAL and backups, snapshots, objects niks3's database already lists). `copy`, not
   `sync`, so nothing is deleted from the only other copy: objects the consumer deleted on Garage since then are back in
   the old bucket (`rclone check` without `--one-way` lists them), to be removed by hand if they matter. If Garage
   cannot be read, those writes are lost: tell the owner before going back. A new attempt starts with an emptied Garage
   bucket at step 1. The R2 mirror resumes only when its source is the bucket the consumer writes to and is complete.

When the last consumer has moved: the old S3 keys are revoked by the owner in the TrueNAS UI and their OpenBao paths
soft-deleted, and the `s3.greyrock.io` route goes. `drone/s3` and `tank/s3` stay until the owner destroys them.

How `s3d` stores objects, in case they are ever needed without it: bucket `<b>`'s objects are plain files under
`/mnt/<pool>/s3/<b>/s3data/`, keyed by their path (`dataset` and `path` per bucket in `/etc/truenas_s3/buckets.conf`;
`s3d`'s own state is in the hidden `.truenas_s3/` beside it).

## Risks and order

- **OpenBao is here.** Every machine and the cluster's ExternalSecrets read from it. While the NAS is
  down, nothing new can read a secret; running services keep what they rendered. Before the install,
  snapshot OpenBao (Raft); dns-01's unlocker must be up so OpenBao unseals on NixOS. The owner picks
  when.
- **Pool import.** NixOS's ZFS must support every feature the pools have active. Compare
  `zpool get all` feature flags on TrueNAS with the nixpkgs ZFS release before the install. The
  pools are never upgraded during the move; a failed install is rolled back by reinstalling TrueNAS
  on the boot NVMe and importing them.
- **Install:** on the boot NVMe only (disko must name it by its stable device id); the data disks are
  not touched. The owner boots the NixOS installer from USB.
- **S3 first:** the consumers are on Garage and have run on it without trouble before the install ("S3" above).
- **Order:** after the other hosts, so comin, the openbao-agent module, the DNSEndpoint names and the CI
  host builds are proven first.

## Status

A box is ticked only when it was verified; the line says how. Each open item is a session of its own, in this order.

- [ ] Inventory from TrueNAS: datasets and properties, NFS exports and their options, users, groups
  and UIDs, snapshot, replication, scrub and SMART tasks, S3 buckets, users and policies, alerts.
- [ ] Garage runs on TrueNAS in Docker (home-ops `docker/nas/04-garage`) beside `s3d`, set up as "Garage's setup" says:
  six empty buckets, one key per consumer in OpenBao, and a test object written, read and deleted through
  `garage.greyrock.io`. No consumer moves yet.
- [ ] The consumers moved to Garage one at a time ("Moving the buckets"), each checked. This may take several sessions;
  tick each bucket when its check passed:
  - [ ] `claude-sync`
  - [ ] `niks3-cache`
  - [ ] `restic-todds-workstation`
  - [ ] `restic-todds-desktop`
  - [ ] `cnpg`, with `offsite-sync`
  - [ ] `kopiur`, with its replication to R2
  - [ ] Cleaned up: the old S3 keys and their OpenBao paths, the `s3.greyrock.io` route, home-ops' docs.
- [ ] ZFS feature flags of `tank` and `drone` compared with the nixpkgs ZFS release.
- [x] S3 service chosen: Garage with garage-ui; MinIO ruled out (owner, 2026-12-21). It replaces `s3d` on TrueNAS,
  before NixOS (owner, 2026-12-23).
- [ ] garage-ui packaged (its flake, `pkgs/` or a container) with Pocket ID login and its own S3 key.
- [ ] zot packaged or containerised.
- [ ] Host configuration in this flake, evaluated and built in CI.
- [ ] OpenBao Raft snapshot taken and verified before the install.
- [ ] Install on the boot NVMe; pools imported; NFS, S3 (Garage on the data it had on TrueNAS), OpenBao,
  registry, Traefik and BGP checked.
- [x] `s3d`'s on-disk layout read: plain object files under `/mnt/<pool>/s3/<b>/s3data/`, one dataset
  per bucket, six buckets on `drone` and `tank` (`ls`, `find` and `/etc/truenas_s3/buckets.conf` on the NAS, 2026-12-21).
- [ ] home-ops `docker/nas`, `ansible/nas` and the docs that name TrueNAS updated in a PR.
- [ ] Cleaned up in the same session ([servers](README.md#how-this-work-runs), [Cleanup checklist](README.md#cleanup-checklist-every-host)):
  `dexd-nas` and `kv/hosts/nas/technitium-dexd`, and every other secret only the TrueNAS
  apps or Docker stacks read; Cloudflare tokens revoked by the owner. Found 2026-12-22 under `kv/hosts/nas/`, each kept
  only if the NixOS host reads it: `cloudflare-r2-openbao-backups` (R2 token), `cloudflare-traefik` (Cloudflare token),
  `google-trust-services-eab`, `openbao-backups-age`, `zot`; `kv/ansible/nas/doco-cd` (goes).
