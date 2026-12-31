# RustFS in place of Garage on the NAS: design

Status: **done**; approved by the owner on 2026-12-30. What runs now is in [NAS](nas.md#rustfs), the record of the move in the [plan](nas-rustfs-plan.md). This page keeps the reasons. Facts were read on 2026-12-30 from both repositories, the NAS (read-only) and
RustFS's source at tag `1.1.0`; what is only planned says so.

## Intent

The owner wants RustFS as the NAS's S3 service, with its Console and a login through Pocket ID. The SSD pool `drone` is rebuilt for
it, because RustFS supports only XFS.

Goals:

- `s3.greyrock.io` answers from RustFS, with every bucket Garage has and every object except those of the restic buckets, which start empty.
- The owner signs in to the Console through Pocket ID and can create a key for another RustFS user there.
- One dead SSD costs no data and does not stop S3.
- The last 7 days of deleted or overwritten objects can be recovered, as the daily ZFS snapshots of `drone` allow today.

Not goals: a second node, public access to the Console, new offsite copies, a change to `tank` beyond a temporary dataset.

It has failed if a B2 copy is emptied by a mirror of an incomplete bucket, if a key is shared or reused, or if Garage's data is destroyed
before RustFS is proven.

## Decisions

| Who | Decision |
|---|---|
| Owner, 2026-12-30 | RustFS replaces Garage; `drone` is rebuilt |
| Owner, 2026-12-30 | RustFS 1.1.0 with the OIDC fix as a patch. It starts there, so there is no upgrade or downgrade to handle |
| Owner, 2026-12-30 | All buckets switch at once, after a copy made while everything runs |
| Owner, 2026-12-30 | The restic buckets are not copied: each desktop makes a new backup. Their history on Garage goes at the clean-up |
| Owner, 2026-12-23 | `s3.greyrock.io` stays the S3 name |
| Owner, 2026-12-30 | Four XFS drives, `EC:2` |
| Owner, 2026-12-30 | 7 days of old versions on every bucket except the two caches |
| Owner, 2026-12-30 | The Console is `rustfs.greyrock.io`; `garage.greyrock.io` goes |

## Approaches

**Disks**

| Way | For | Against |
|---|---|---|
| **Four XFS drives, RustFS `EC:2` (chosen)** | The layout RustFS recommends. Data survives two dead drives, and RustFS repairs damaged shards | About 1.45 TiB usable instead of 2.0; no ZFS snapshots |
| Four XFS drives, `EC:1` | About 2.2 TiB usable | Survives one dead drive. The space is not needed: all objects are 318 GiB |
| RustFS on the present raidz1 | No rebuild, snapshots stay | Upstream says to avoid ZFS and has no plan to support it |

**Switching**

| Way | For | Against |
|---|---|---|
| **All buckets at once (chosen)** | One change to Caddy and one to the consumers; one point to go back to | Every S3 consumer waits during the last pass |
| One bucket at a time | Smaller steps | Both services need to share `s3.greyrock.io` by path, with a deployment per bucket |

**Package**

| Way | For | Against |
|---|---|---|
| **Recipe from the flake's `nixpkgs` (unstable), plus the patch (chosen)** | It is at 1.1.0 there; the servers' release has 1.0.6 | Built here, not downloaded |
| The upstream binary | No build | Cannot be patched, so no OIDC login |

## Today

- `drone` is a raidz1 of four Intel SSDs of 745 GiB and holds only Garage: `drone/garage/data` and `drone/garage/meta`, 380G with
  snapshots. SMART: no reallocated sectors, wear indicator 81 to 87 of 100.
- `tank` has 171T free.

| Bucket | Size | Objects | Copy elsewhere |
|---|---|---|---|
| `restic-todds-desktop` | 182.8 GiB | 11391 | the files are on the desktop |
| `niks3-cache` | 31.6 GiB | 38048 | none, can be rebuilt |
| `kopiur` | 31.4 GiB | 26521 | B2 |
| `restic-todds-workstation` | 29.3 GiB | 1857 | the files are on the workstation |
| `silo-assets` | 26.7 GiB | 197251 | none; most can be downloaded again |
| `nextcloud` | 8.8 GiB | 496 | B2, encrypted |
| `cnpg` | 7.3 GiB | 21300 | B2 |
| `kritika-cache` | 27.9 MiB | 1 | none, a cache |
| `silo-private`, `restic-andys-desktop` | empty | 0 | none |

## Design

### Package

- `rustfs` from the flake input `nixpkgs`, with the commit `78e86a8732352fb38a7236f16127ac3a847f6e16` of `rustfs/rustfs` (pull request 10670) as a
  patch file in `pkgs/rustfs/`. `git apply --check` against tag `1.1.0` passes. The patch changes no dependency.
- When `nixpkgs` moves to a release that has the fix, the patch no longer applies and the build fails. That is the signal to drop it.
- nixpkgs says a build can take over 5 hours on 2 cores. The CI job stops at 90 minutes and is capped at 12 cores, so the package gets a pull request of
  its own, with a longer job timeout for as long as it needs. After it, the package is in the cache.
- The client `rc` (`rustfs-cli`) is installed on the NAS.

### Disks

- Each SSD is one whole-disk XFS filesystem, labelled `RUSTFS0` to `RUSTFS3` and mounted by label at `/mnt/rustfs/0` to `/mnt/rustfs/3` with
  `noatime` and `nofail`. The disks are `ata-INTEL_SSDSC2BB800G4_` followed by `BTWL421602AP800RGN`, `PHWL5034005A800RGN`, `PHWL503400YV800RGN` and
  `BTWL503001EB800RGN`.
- RustFS starts with three of the four mounted. So the unit is ordered after the mounts (`Wants`, `After`), not bound to them
  (`RequiresMountsFor`).
- A missing drive must never be replaced by a directory on the system disk. The mount points are `root`, mode `0000`; the root of each XFS filesystem belongs to
  `rustfs` and is given to it once, when it is formatted. No tmpfiles rule may touch either.
- XFS filesystems are not in disko: disko never touches the data disks.

### Service

`nixos/modules/nas/rustfs.nix`, trait `rustfs`, on nixpkgs' `services.rustfs`:

| Setting | Value |
|---|---|
| `RUSTFS_VOLUMES` | `/mnt/rustfs/{0...3}` |
| `RUSTFS_ADDRESS`, `RUSTFS_CONSOLE_ADDRESS` | `127.0.0.1:9000`, `127.0.0.1:9001` |
| `RUSTFS_REGION` | `us-east-1` |
| `RUSTFS_STORAGE_CLASS_STANDARD` | `EC:2`, written out although it is the default |
| `RUSTFS_DURABILITY_MODE` | `strict`, also the default: an acknowledged write is on disk |
| `RUSTFS_CHECK_UPDATE` | `false` |
| `RUSTFS_HTTP1_HEADER_READ_TIMEOUT` | `180`: Caddy keeps an idle connection for 2 minutes and RustFS only for 75 s by default, so an upload on a connection it had just closed would fail |
| `RUSTFS_BROWSER_REDIRECT_URL` | `https://rustfs.greyrock.io` |
| `RUSTFS_OUTBOUND_ALLOW_ORIGINS` | `https://auth.greyrock.io`: at home it resolves to a private address, which RustFS otherwise refuses |

- The module makes a tmpfiles rule from `RUSTFS_VOLUMES`, which would be a directory with the braces in its name. It is overridden.
- `RUSTFS_VOLUMES` is meant for one path in the module, and `PrivateDevices` hides the disks from the service. The VM test shows whether RustFS accepts both.
- Caddy: `s3` goes to port 9000 (at the switch), `rustfs` to port 9001. The router from the internet still passes only reads of Silo's two buckets.

### Login

- A new Pocket ID client `rustfs` with PKCE, for the new group `rustfs-admins`, callback
  `https://rustfs.greyrock.io/rustfs/admin/v3/oidc/callback/default`, scopes `openid,profile,email,groups`.
- Members of `rustfs-admins` get `consoleAdmin` through the groups claim. RustFS takes a claim value as the name of a policy, so either a RustFS
  group of that name has the policy attached, or a policy of that name grants the same. The trial login decides which works; what counts is that
  the owner can create a key for another user.
- `RUSTFS_IDENTITY_OPENID_ROLE_POLICY` is not used: it gives every login full access.
- The root key is for setup and for when Pocket ID is down. No consumer uses it.

### Buckets and permissions

- Each consumer is its own RustFS user with one access key and one policy for its bucket. No key hangs on an OIDC login:
  users report such keys failing on 1.1.0, cause unknown.
- A consumer may list, read, write and delete in its bucket, and nothing else. It may not delete an old version (`s3:DeleteObjectVersion`) or change versioning, so a stolen
  desktop key cannot destroy the last 7 days. The two `offsite-sync` keys only read. `niks3` may also set lifecycle rules, and `silo` CORS rules, as today.
- Versioning is on, with old versions expiring after 7 days, for all buckets except `niks3-cache` and `kritika-cache`.
- `kritika-cache` keeps its 20 GiB quota and 3-day expiry. niks3 sets its own rule at its start.

### Monitoring

- `/health/ready` is watched by the cluster's Gatus through `s3.greyrock.io`, on the internal address only.
- An alert fires when one of the four mounts is missing or reports a device error, from node-exporter's filesystem metrics. It replaces what
  `ZfsUnexpectedPoolState` did for `drone`.
- smartd and smartctl-exporter keep watching the SSDs.
- RustFS exports its own metrics only over OTLP. They are not collected in this change.

### Credentials

All new; none of Garage's values is used again.

| Name at the issuer | Issuer | Stored at | Used by |
|---|---|---|---|
| none (random values) | generated, not issued | `kv/hosts/nas/rustfs#access_key`, `#secret_key` | RustFS root |
| OIDC client `rustfs` | Pocket ID | `kv/cluster-push/pocket-id-rustfs#client_id`, `#client_secret` | RustFS |
| `kopiur`, `cnpg`, `offsite-sync-cnpg`, `niks3`, `kritika`, `nextcloud`, `offsite-sync-nextcloud`, `silo` | RustFS on `nas` | `kv/cluster/rustfs-s3-<name>` | the consumer of that name |
| `restic-todds-desktop`, `restic-todds-workstation`, `restic-andys-desktop` | RustFS on `nas` | `kv/workstation/rustfs-s3-<name>` | restic on that desktop |

Two more exist only for the move, one on each side, because no consumer's key and not the root key may do it: `migration-rustfs` on Garage (only reads the seven buckets that are copied; the way back would first give it writing)
at `kv/hosts/nas/garage-s3-migration-rustfs`, and `migration-rustfs` on RustFS (reads and writes every bucket) at `kv/hosts/nas/rustfs-s3-migration`. Both are revoked in step 11.

home-ops' `scripts/openbao/nixos_hosts.yaml` gets `cluster-push/pocket-id-rustfs` for `nas`.

## Order

Each step ends in a state that can stay. The owner runs every disk step and gives a separate go for steps 4, 5 and 8; the agent gives the exact commands.

1. **Package.** The patched build goes to the cache.
2. **VM test.** `nixos/tests/nas.nix` gets four small disks and RustFS. It shows: S3 through Caddy; the OIDC redirect carries the cookie `rustfs_oidc_state`; reading and writing
   with one drive missing, also after a restart; nothing written below an unmounted mount point; a policy that refuses another bucket and `DeleteObjectVersion`.
3. **Trial login, before any disk is touched.** First live: the Pocket ID client, group and PushSecret, the OpenBao policy `host-nas` and RustFS's root key. Then RustFS runs on the NAS on
   a temporary directory of the system disk, with only the Console name. The owner signs in through Pocket ID and creates a key for a test user; the key works, also after a
   restart. The directory is deleted afterwards. **If the login fails, stop here:** Garage and `drone` are as they were, and the owner decides whether to go on without it.
4. **Garage to `tank`.** Send both datasets to `tank/garage` while Garage runs. Then stop Garage, send the rest and deploy the change that points Garage at `/mnt/tank/garage` and replaces
   `drone/garage/*` with `tank/garage/*` in `zfs.datasets`, so nothing mounts or snapshots `drone` any more. Check object counts, a restic check, a WAL upload and a Nextcloud file.
   S3 is slower from here: every write waits for the hard drives.
5. **`drone` goes.** Only after step 4 is verified and recorded: `zpool destroy drone`, then format the four SSDs. This cannot be undone.
6. **RustFS on the four SSDs, empty.** The login once more. One SSD is unmounted and mounted again while a test bucket is read and written, and RustFS repairs it.
7. **Buckets, users, policies, keys, first copy.** rclone on the NAS, `127.0.0.1:3900` to `127.0.0.1:9000`, with `--metadata`, while the consumers keep using Garage. The restic buckets
   are left out here and in step 8: about 106 GiB to copy instead of 318.
   Then `rclone check --download` for every copied bucket: all differences must be objects changed since the copy. This long read happens here, not during the outage.
   The final changes to nix-config and home-ops are reviewed and green, and nothing else is merged in either repository until step 9 is done: the checks of both need services that step 8 stops.
8. **The switch.** S3 consumers are down from here until step 9.
   1. Suspend both B2 mirrors (home-ops `docs/backups/restore-from-b2.md`). Suspend `ClusterRepository/nas` and the Flux Kustomization `kopiur-repository`, scale the Kopia server
      to 0, and wait until no job and no Snapshot deletion is left, as in the last move ([NAS](nas.md#moving-the-buckets), step 3).
   2. Stop Nextcloud, Silo, niks3 and the restic timers. Kritika's cache may fail meanwhile.
   3. Take every consumer's key off its bucket in Garage (`garage bucket deny`). Garage then refuses them all, also PostgreSQL, which keeps its WAL and retries. Nothing can be
      written to Garage after the last copy.
   4. Last `rclone sync`, a dry run first, then `rclone check` for every copied bucket: 0 differences in names and sizes, and `--download` for the objects this pass changed.
   5. Turn on versioning and the lifecycle rules, so the copy itself leaves no old versions.
   6. Merge both changes. On the NAS, `comin confirmation accept` deploys Caddy's `s3` to RustFS at once instead of after its hour. The consumers get their new keys, which Garage does not know.
   7. **Limit: 2 hours from 8.3.** Held WAL fills the database volumes, the smallest of which (niks3) has 2 GiB. If 8.6 is not reached by then, give the keys their access to Garage back
      (`garage bucket allow`) and start the consumers there.
9. **Start and check each consumer,** reading and writing: a WAL upload and a base backup of every database; a kopiur snapshot and a restore; a Nextcloud upload and an old file; Silo artwork at
   home and from outside; a niks3 push and fetch; on both desktops a first restic backup into the empty bucket, `restic check` and the restore of one file.
   Until both have passed, the old repositories stay on Garage.
10. **Mirrors.** `offsite-sync`: an rclone dry run for each bucket first, which may delete and upload only what changed since the last good run. kopiur has no dry run: compare the
    blob names in RustFS and B2, and resume only when B2 has nothing that RustFS lacks apart from blobs deleted since the last run. Its first run uploads the whole repository again, about 31 GiB,
    because the copy made every blob newer.
11. **Clean up,** once every consumer and one nightly run of each backup and mirror are good, and the owner says so: Garage, garage-ui and their modules, `tank/garage`, all of Garage's keys and
    OpenBao paths, the two migration keys, the Pocket ID client and group of garage-ui, the package `pkgs/garage-ui`, and every mention in both repositories' docs.

### Going back

- Before step 5: Garage can return to `drone`, after what it wrote on `tank` is sent back ([plan](nas-rustfs-plan.md), task 4).
- Up to step 8.6: give the keys their access to Garage back and start the consumers; Garage has everything.
- After it: stop the consumers, `rclone copy` what they wrote from RustFS to Garage, check it, revert both changes and give the old keys their access back. Garage's keys are kept until step 11.
- After step 11 there is no way back.

## Known risks

- `silo-assets`, `silo-private` and the caches have no copy outside the NAS. For the restic buckets a RustFS bug costs the backups and their history, not the files, unless
  that desktop's disk fails too.
- 1.1.0 handles bulk deletes one at a time per drive (`rustfs/rustfs` issue 10775, open). restic prune, kopiur maintenance and retention of WAL delete in bulk; step 9 times one of each.
- Deleting with versioning on frees space only after 7 days.

## Left to the builder

Names of files and units, how the test gets its four disks, the exact alert expression, rclone's transfer settings, and whether the unit is nixpkgs' module or our own if overriding it gets longer than writing it.
