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
  - `drone`: 4x Intel SSD raidz1 on an internal enclosure. Holds the S3 buckets (`/mnt/drone/s3/`).
  - `boot-pool`: one NVMe, TrueNAS's own. Replaced by the NixOS install.
- **NFS** to the cluster: `/mnt/tank/media` (ten mounts) and `/mnt/tank/apps/paperless`, server
  `nas.internal.greyrock.io`.
- **S3** (`s3.greyrock.io`): TrueNAS's built-in S3 service (unit `truenas_s3`, binary `s3d`) on
  `10.1.20.12:9000`, published through Traefik. Buckets and users:
  - `kopiur`: cluster app backups (kopiur), mirrored to R2.
  - `cnpg`: CloudNativePG backups, mirrored to R2 by `offsite-sync`.
  - `niks3-cache`: this flake's binary cache; not mirrored, rebuildable.
  - one restic bucket per desktop ([backup](../backup.md)).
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
| dexd | our package (`pkgs/`, shared with the dns hosts) | |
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

The buckets move with `rclone copy` (never `sync`, which deletes destination
objects) from `s3d` into new, empty buckets: a first copy while everything runs, a final copy after
the writers (kopiur, CloudNativePG, niks3, restic) are stopped, then `rclone check` between source and
destination before anything points at the new service. `s3d` and its data stay untouched until the
consumers are verified on the new one. The endpoint stays `s3.greyrock.io`, and every consumer gets
new keys: one key pair per consumer, never shared, stored in OpenBao.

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
- **Order:** after the other hosts, so comin, the vault-agent module, the dexd package and the CI host
  builds are proven first.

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
- [ ] Buckets copied (`rclone copy`, final copy with writers stopped, `rclone check` clean) and every S3
  consumer moved to new keys.
- [ ] home-ops `docker/nas`, `ansible/nas` and the docs that name TrueNAS updated in a PR.
