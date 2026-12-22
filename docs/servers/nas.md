# NAS: from TrueNAS SCALE to NixOS

A separate item of the [servers plan](README.md): replacing TrueNAS SCALE on `nas` with NixOS from
this flake. It is planned apart from the other hosts because the NAS holds the data (two ZFS pools),
the S3 service the backups and caches use, and the OpenBao every other machine reads its secrets
from. Keep the status below true.

Last updated: 2026-12-21.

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
| S3 service | `services.garage`, with garage-ui | see "S3" below |
| FRR | `services.frr` | same BGP session and announcement |
| Traefik | `services.traefik` | TrueNAS-run services in its file provider go away |
| dexd | not run | its names become a DNSEndpoint in home-ops, as the resolvers' did ([servers](README.md#decisions)) |
| node-exporter, smartctl-exporter | `services.prometheus.exporters.node`, `.smartctl` | add a ZFS exporter or node-exporter's ZFS collector |
| CoolerControl | `programs.coolercontrol` | |
| zot | not in nixpkgs | package it (Go) or run its image with `virtualisation.oci-containers` |
| OpenBao | `services.openbao` | same Raft data and transit seal config; nightly R2 snapshot as a systemd timer |
| doco-cd | not needed | comin deploys |

### S3

TrueNAS's `s3d` is replaced by **Garage** (owner's choice, 2026-12-21), managed through
**[garage-ui](https://github.com/noooste/garage-ui)**. MinIO is ruled out.

- **Garage:** nixpkgs `garage_2` with the NixOS module `services.garage`. One node, replication
  factor 1; metadata and data directories on datasets of the SSD pool `drone`, which sanoid snapshots.
  Garage keeps its own storage format, so buckets are copied in (below), not reused in place.
- **garage-ui:** needs Garage 2.1.0 or later (its README). Login through Pocket ID (OIDC), not the
  Garage admin token. Give it its own S3 key (`s3_access_key` / `s3_secret_key`): without one it reads
  key secrets through the admin API, and an admin token allowed to do that can read every key's secret
  (README). Its repository has a `flake.nix` and a `nix/` directory; whether they provide a package is
  not checked yet. If not, package it in `pkgs/` (Go backend, Node frontend) or run its image with
  `virtualisation.oci-containers`.
- Not yet tested: kopiur, CloudNativePG (Barman), niks3 and restic against Garage.

#### Moving the buckets

TrueNAS and Garage never run at the same time, so the data moves through the pool, not over S3.
`s3d` keeps each bucket's objects as plain files: bucket `<b>` is the dataset `<pool>/s3/<b>`
(`dataset` and `path` per bucket in `/etc/truenas_s3/buckets.conf`), and its objects are the files
under `/mnt/<pool>/s3/<b>/s3data/`, keyed by their path (`s3d`'s own state is in the hidden
`.truenas_s3/` beside it). Read on the NAS on 2026-12-21:

| Bucket | Dataset | Size |
|---|---|---|
| `kopiur` | `drone/s3/kopiur` | 51G |
| `niks3-cache` | `drone/s3/niks3-cache` | 14G |
| `cnpg` | `drone/s3/cnpg` | 7.3G |
| `claude-sync` | `drone/s3/claude-sync` | 365M |
| `restic-todds-desktop` | `tank/s3/restic-todds-desktop` | 162G |
| `restic-todds-workstation` | `tank/s3/restic-todds-workstation` | 5.6G |

Free space (`zfs list -o name,avail`, 2026-12-21): `tank` 171T, `drone` 1.96T; the whole 240G
copy fits on either.

The file paths are the object keys: in `cnpg` the files sit at `<serverName>/wals/<segment
directory>/<file>`, which is Barman's key layout under `destinationPath: s3://cnpg/` (home-ops
`kubernetes/components/cnpg/base/objectstore.yaml`); `niks3-cache` holds `nar/`, `log/` and
`<hash>.narinfo` at its root, the binary cache key layout; `kopiur` holds kopia's blob names
(`_log_…`, `q…`) at its root. Step 1 confirms it per bucket, the restic buckets included, against an
S3 listing.

1. On TrueNAS, before the install: stop the writers (kopiur, CloudNativePG backups, niks3,
   claude-sync, the desktops' restic timers) or let them fail for the duration, and take recursive
   snapshots `drone/s3@pre-nixos` and `tank/s3@pre-nixos`. The R2 mirrors of `kopiur` and `cnpg` are the second copy. Then, per
   bucket, compare the key listing over S3 (`rclone lsf -R --files-only s3d:<b>`, with that bucket's
   current key) with the file listing (`cd /mnt/<pool>/s3/<b>/s3data && find . -type f | sed 's|^\./||'`),
   both sorted: they must be identical before going on. Keep the S3 listing (`keys-<b>.txt`, on
   `drone`, outside `drone/s3`) for step 4.
2. Install NixOS on the boot NVMe; `tank` and `drone` are imported with their `s3` datasets untouched.
3. Garage starts with its metadata on the SSD pool (`drone/garage/meta`) and its data on `tank`
   (`tank/garage/data`), where the largest buckets already live; Garage places data per node, not per
   bucket. Create the six buckets and one key per consumer.
4. On the NAS, per bucket: `rclone copy /mnt/<pool>/s3/<b>/s3data garage:<b>` (local files into
   Garage on localhost; `copy`, never `sync`). rclone writes each file to the key equal to its path
   relative to `s3data/`. Then two checks, both clean: `rclone check /mnt/<pool>/s3/<b>/s3data
   garage:<b>` (contents), and `rclone lsf -R --files-only garage:<b>`, sorted, identical to
   `keys-<b>.txt` from step 1 (the keys consumers ask for).
5. Point each consumer at Garage with its new key (endpoint still `s3.greyrock.io`) and check it reads
   and writes: a kopiur snapshot and restore, a CloudNativePG backup, a Nix substitute from niks3,
   a claude-sync pull, a restic backup and `restic check` from each desktop.
6. `drone/s3`, `tank/s3` and their snapshots stay until every consumer is verified; the owner destroys
   them.

Not carried over: per-object metadata that `s3d` kept in `.truenas_s3/` (content types and the
like). None of these consumers is known to depend on it; the checks in step 5 confirm that.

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
- **Order:** after the other hosts, so comin, the openbao-agent module, the DNSEndpoint names and the CI
  host builds are proven first.

## Status

A box is ticked only when it was verified; the line says how.

- [ ] Inventory from TrueNAS: datasets and properties, NFS exports and their options, users, groups
  and UIDs, snapshot, replication, scrub and SMART tasks, S3 buckets, users and policies, alerts.
- [ ] ZFS feature flags of `tank` and `drone` compared with the nixpkgs ZFS release.
- [x] S3 service chosen: Garage with garage-ui; MinIO ruled out (owner, 2026-12-21).
- [ ] Garage tested with kopiur, CloudNativePG, niks3 and restic.
- [ ] garage-ui packaged (its flake, `pkgs/` or a container) with Pocket ID login and its own S3 key.
- [ ] zot packaged or containerised.
- [ ] Host configuration in this flake, evaluated and built in CI.
- [ ] OpenBao Raft snapshot taken and verified before the install.
- [ ] Install on the boot NVMe; pools imported; NFS, S3, OpenBao, registry, Traefik and BGP checked.
- [x] `s3d`'s on-disk layout read: plain object files under `/mnt/<pool>/s3/<b>/s3data/`, one dataset
  per bucket, six buckets on `drone` and `tank` (`ls`, `find` and `/etc/truenas_s3/buckets.conf` on the NAS, 2026-12-21).
- [ ] Buckets copied from those files into Garage (`rclone copy`, `rclone check` clean) and every S3
  consumer moved to new keys and checked (Moving the buckets, step 5).
- [ ] home-ops `docker/nas`, `ansible/nas` and the docs that name TrueNAS updated in a PR.
- [ ] Cleaned up in the same session ([servers](README.md#how-this-work-runs), [Cleanup checklist](README.md#cleanup-checklist-every-host)):
  `dexd-nas` and `kv/hosts/nas/technitium-dexd`, the S3 keys the move replaced, and every other secret only the TrueNAS
  apps or Docker stacks read; Cloudflare tokens revoked by the owner. Found 2026-12-22 under `kv/hosts/nas/`, each kept
  only if the NixOS host reads it: `cloudflare-r2-openbao-backups` (R2 token), `cloudflare-traefik` (Cloudflare token),
  `google-trust-services-eab`, `openbao-backups-age`, `zot`; `kv/ansible/nas/doco-cd` (goes).
