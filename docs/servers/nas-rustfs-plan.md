# RustFS in place of Garage on the NAS: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`)
> syntax for tracking. Tick a step only with the command and result that verified it, on the line below it.

**Goal:** every S3 consumer reads and writes on RustFS at `s3.greyrock.io`, the owner signs in at `rustfs.greyrock.io` through Pocket ID, and Garage is gone.

**Architecture:** nixpkgs' `services.rustfs` with a patched package and our module around it, on four XFS disks. RustFS runs beside Garage until
one switch: a line in the Caddy sites here and new keys in home-ops.

**Tech Stack:** NixOS, RustFS, `rc`, rclone, Caddy, OpenBao, Pocket ID, Flux.

**Spec:** [nas-rustfs.md](nas-rustfs.md). Task numbers are its step numbers ("Order"). Its decisions are closed; read both.

## Global Constraints

- RustFS 1.1.0 with the commit `78e86a8732352fb38a7236f16127ac3a847f6e16`. Checked on 2026-12-30: 1.1.0 is the newest release, and the commit is in none
  (`gh api repos/rustfs/rustfs/releases`, `compare/78e86a87...1.1.0` answers `diverged`). Tell the owner before moving to another version.
- `/mnt/rustfs/{0...3}`, labels `RUSTFS0` to `RUSTFS3`, `EC:2`, `strict`, region `us-east-1`, ports `127.0.0.1:9000` (S3) and `127.0.0.1:9001` (Console).
- Every credential is new, has one consumer and its own path, and is recorded in the pull request that wires it up and in the path's custom metadata.
- **The owner's go, each asked for separately with the exact change:** before tasks 4, 5, 8 and 11. He signs in for task 3. A merge in
  `greyrock-labs/pocket-id-provision` also waits for him.
- The owner runs every disk step and every step on the NAS, unless he asks the agent to. Commands for him are one fish block.
- A merge deploys: home-ops at once, the desktops and most servers within minutes, the NAS after an hour or at `sudo comin confirmation accept`.
- Agents watch a NAS deployment with the metric `comin_deployment_info`, not over SSH: a session that closes during a switch makes it fail.

## Review Focus

What the design implies, and the task whose test pins it:

1. An SSD is missing at boot: S3 still answers, and nothing is written to the system disk below the mount point (task 2).
2. Caddy reuses a connection RustFS has just closed, and an upload fails. RustFS closes idle ones after 75 s, Caddy keeps them 2 minutes, so
   `RUSTFS_HTTP1_HEADER_READ_TIMEOUT` is set to 180 (task 2: an upload after 100 s of silence).
3. A Pocket ID user outside `rustfs-admins` reaches the login: no access (task 2, with a stand-in for Pocket ID).
4. A new secret is not in OpenBao yet when the NAS's agent wants it: the agent exits and no other secret is renewed. The order in task 3 prevents it.
5. The NAS deploys while niks3 or Garage is down: its system must be built before S3 stops (tasks 4 and 8 check it first).

## Files

| File | What it is for | Task |
|---|---|---|
| `pkgs/rustfs/package.nix`, `pkgs/rustfs/oidc-state-cookie.patch` | the patched package, flake output `rustfs` | 1 |
| `nixos/modules/nas/rustfs.nix` | trait `rustfs`, option `mySystem.rustfs.disks`, unit, mounts, Console site, secret `rustfs-env` | 2 |
| `scripts/rustfs-setup.sh` | the consumers' policies, and making users and buckets with them | 2 |
| `nixos/tests/nas.nix`, `nas.py`, `oidc.py` | the VM test; `oidc.py` stands in for Pocket ID | 2 |
| home-ops `kubernetes/apps/auth/pocket-id-operator/instance/` | `pocketidoidcclient-rustfs.yaml`, `pushsecret-rustfs.yaml` | 3 |
| home-ops `scripts/openbao/nixos_hosts.yaml`, `policies/host-nas.hcl` | the NAS may read the client's credentials | 3 |
| `nixos/hosts/nas/default.nix` | the trait, later the disks | 3, 6 |
| `nixos/modules/nas/garage.nix` | paths on `tank`; loses `s3` at the switch | 4, 8 |

## Task 1: Package

**Interfaces:** produces the flake output `packages.x86_64-linux.rustfs`, made by `pkgs/rustfs/package.nix`, a function of `{ rustfs }` (the flake's `nixpkgs`).

- [x] Build it on todds-workstation with a cap of 8 cores and note time and peak memory: `nix build -L --cores 8 .#rustfs`. The patch applies and the build ends.
      2026-12-30: ended without errors after 67 minutes, 22 GB of memory at the peak; `rustfs --version` answers `rustfs 1.1.0`.
- [x] Set `timeout-minutes` of the job `Flake check` from that time, with a margin for the runner's slower node, and say in `docs/ci.md` that it goes back to 90
      once the package is in the cache. The merge queue's `check_response_timeout_minutes` (180) is the owner's; it matters only when `main` moved.
      2026-12-30: 180 for that one pull request.
- [x] Row in `docs/dependencies.md`: nothing updates it by itself; a new nixpkgs release breaks the patch, which is the signal to drop it.
- [x] One pull request. CI is green, and the cache answers for the output's `.narinfo` with 200.
      2026-12-30: nix-config#32, green; the `.narinfo` answers 200. On the runner, with 12 cores, evaluating and building took 54 minutes.
- [x] Put the timeout back to 90 in task 2's pull request.

## Task 2: Module and VM test

**Interfaces:**

- `mySystem.traits.rustfs` (bool). `mySystem.rustfs.disks`: list of filesystem labels, default `[ ]`. Label *n* is mounted at `/mnt/rustfs/<n>` with `noatime` and `nofail`.
  With no disks RustFS keeps its data in `/var/lib/rustfs-trial` on the system disk, without a storage class: that is task 3.
- `scripts/rustfs-setup.sh policy <consumer>` prints that consumer's policy; `scripts/rustfs-setup.sh consumers` prints name, OpenBao path and buckets.

The test comes first. In `nas.py`, each a `check(...)`:

- [x] `RustFS through Caddy`: an object put through a Caddy site for port 9000 comes back identical, also a multipart upload; `/health/ready` answers 200; an upload after 100 s of silence works.
- [x] `RustFS login`: `GET https://rustfs.greyrock.io/rustfs/admin/v3/oidc/authorize/default` answers 302 to `auth.greyrock.io` with `Set-Cookie: rustfs_oidc_state=`. The login completed
      against `oidc.py` with the group `rustfs-admins` can create a key for another RustFS user, and that key works after a restart. Without the group it can't list buckets.
- [x] `RustFS with a disk missing`: with one of four unmounted, an old object reads and a new one is written; the same after a restart; the directory below the mount point is empty; after mounting it again
      and a heal, the new object reads with two *other* disks unmounted.
- [x] `RustFS policies`: `kopiur`'s key reads, writes and deletes in `kopiur`; it is refused in `cnpg`, for `DeleteObject` with a version ID, and for changing versioning. `offsite-sync-cnpg`'s can't write.
      A deleted object of a versioned bucket can be restored.
- [x] Run it and see it fail: `scripts/flake-vm-tests.sh`.
      2026-12-30: with nixpkgs' RustFS only the login fails (no `set-cookie` in the redirect), which is what the patch fixes.
- [x] Write the module: the design's table "Service", `RUSTFS_HTTP1_HEADER_READ_TIMEOUT = 180`, `RUSTFS_TRUSTED_PROXY_NETWORKS` left at its default (loopback, where Caddy is), the OIDC settings, `rc` and rclone in
      `environment.systemPackages`. The module's tmpfiles rule is off. The unit has `Wants` and `After` on the mounts.
- [x] Run it and see it pass (2026-12-30, `nix build -L .#checks.x86_64-linux.nas` with the patched package: every check passes, 213 s). Then `scripts/flake-check.sh` and `scripts/flake-lint.sh`.
      Both scripts' checks pass (`nix flake check --no-build`, and the check `lint`).
- [x] One pull request together with task 3's host change if that is ready, otherwise alone: with the trait off on the NAS, nothing changes there.
      2026-12-30: nix-config#35, both together, merged green.

## Task 3: Trial login

Nothing here touches a data disk. In this order, because a secret the NAS can't read stops its agent (Review Focus 4):

- [x] `greyrock-labs/pocket-id-provision`: `groups/rustfs-admins.yaml` with the owner in it. **Merge on the owner's go.**
      2026-12-30: pocket-id-provision#5, on the owner's approval; Flux applied it and the other users and groups are still there.
- [x] home-ops pull request: the client (PKCE on, `allowedUserGroups` `rustfs-admins`, the callback of the design), the PushSecret to `kv/cluster-push/pocket-id-rustfs`, `nixos_hosts.yaml` and the regenerated
      `host-nas.hcl`, the credentials' records. After the merge the client and PushSecret are `Ready`.
      2026-12-30: home-ops#95; the Kustomization and the PushSecret are `Ready`.
- [x] Owner: `scripts/openbao/apply.py policies` from an up-to-date home-ops.
      2026-12-30: `policies: no change` after writing, `policies: applied`.
- [x] Agent: random `access_key` and `secret_key` in `kv/hosts/nas/rustfs`, with metadata. Never printed.
      2026-12-30: version 1.
- [x] Check that the policy `host-nas` names `pocket-id-rustfs` and that both paths have their keys.
      2026-12-30: both have their two keys. The agent may not read policies; `apply.py` compared the live one with the file.
- [x] nix-config pull request: `traits.rustfs = true` on the NAS, no disks, `kubernetes/dns/dnsendpoint.yaml` from `scripts/dns-records.sh`. Deployed: `https://rustfs.greyrock.io/` answers and `s3.greyrock.io` is still Garage.
      2026-12-30: nix-config#35. `/rustfs/console/` and `/health/ready` answer 200, `s3.greyrock.io` answers as Garage.
- [x] Agent, from the workstation with the root key: the RustFS group `rustfs-admins` with `consoleAdmin`, and a user `trial`.
      2026-12-30: `rc admin group info` names `consoleAdmin`; `trial` may use only the bucket `trial`.
- [x] **Owner:** signs in at `https://rustfs.greyrock.io` through Pocket ID and creates a key for `trial`. The key works, also after `sudo systemctl restart rustfs`.
      2026-12-30: the key's parent is `trial`; a signed PUT and GET answer 200, and the GET again after the restart.
- [ ] **If the login fails, stop.** Garage and `drone` are as they were; the owner decides.

## Task 4: Garage to `tank`

**Needs the owner's go.** S3 is down for the last send and one deployment, minutes.

- [x] Pull request ready and green, not merged: `garage.nix` with `/mnt/tank/garage/{meta,data}`, `zfs.datasets` with `tank/garage/data` and `tank/garage/meta` (7 daily) in place of `drone/garage/*`, the VM test, the docs.
      2026-12-30: nix-config#36.
- [x] Owner's go, and while Garage runs (fish):

  ```fish
  sudo zfs snapshot -r drone/garage@move1
  and sudo zfs create -u tank/garage
  and sudo zfs send -L drone/garage/data@move1 | sudo zfs receive -u -o recordsize=1M tank/garage/data
  and sudo zfs send drone/garage/meta@move1 | sudo zfs receive -u -o recordsize=16K tank/garage/meta
  ```

      2026-12-30: `tank/garage/data@move1` 299G, `tank/garage/meta@move1` 3.14G. `-L` keeps the 1 MiB blocks whole, so every later send of the data needs it too.
- [x] Owner, **before the merge**, so that the unfinished copy is not where the new configuration looks:

  ```fish
  sudo zfs rename -u tank/garage tank/garage-copy
  ```

      comin deploys by itself an hour after its build, whatever the copy's state. Without `tank/garage` the mounts fail and Garage stays down (`RequiresMountsFor`): an outage, not old data.
- [x] Merge. Wait until comin on the NAS has built it and waits for its confirmation: the build reads niks3, which needs Garage.
      2026-12-30: merged as `f09e359`.
- [x] Owner, within the hour. The rename comes only after both sends:

  ```fish
  sudo systemctl stop garage-ui garage
  and sudo zfs snapshot -r drone/garage@move2
  and sudo zfs send -L -i @move1 drone/garage/data@move2 | sudo zfs receive -u -F tank/garage-copy/data
  and sudo zfs send -i @move1 drone/garage/meta@move2 | sudo zfs receive -u -F tank/garage-copy/meta
  and sudo zfs rename -u tank/garage-copy tank/garage
  and sudo comin confirmation accept
  ```

      If it stops before the last line, `sudo systemctl start garage garage-ui` serves from `drone` again; then revert the change before the hour is over.
      2026-12-30: comin was confirmed before the last send, so the deployment failed and Garage stayed down for about two minutes, as intended. The block without its last line, then
      `systemctl start garage garage-ui`, put it right. comin sets the boot default only after a deployment that succeeded, so it was set by hand (`nix-env --profile /nix/var/nix/profiles/system --set`, `switch-to-configuration boot`).
- [x] Verified: `@move2` has the same `guid` on both pools for data and metadata, which shows the copy is complete; `findmnt` shows `tank/garage/*` and no `drone/*`; `restic check` on a desktop;
      a WAL upload (`pg_switch_wal()`, then `ContinuousArchiving` true); a Nextcloud file opens. Bucket counts are no proof here, because the consumers go on writing.
      2026-12-30: equal `guid`s (`4870834283056825624` data, `18199948627165702259` metadata); mounts as expected; the WAL of three databases archived at once; three Nextcloud files read back whole. No restic check (owner).
- **Going back** once Garage has run on `tank`, possible only until task 5 (done on 2026-12-30): `drone` lacks everything written since `@move2`, so changing the configuration back is not enough. Stop Garage, snapshot `tank/garage` recursively,
  send both datasets back with `-i @move2`, compare the `guid`s, then revert. After a reboot `drone` is no longer imported, because no dataset of it is listed: `sudo zpool import -N drone` first.
- [x] Record all of it here before asking for task 5.
      Done, above.

## Task 5: `drone` goes

**Needs the owner's go. Cannot be undone.**

Garage's daily snapshots from before the move go with it: they were not sent, and `tank/garage/*` has only those made since. The request for the go says so, with the date of the oldest one on `tank`.

- [x] Task 4 is ticked, and `zfs list -r drone` shows nothing but the two datasets that were moved.
      2026-12-30: only `drone/garage/{data,meta}`, neither mounted.
- [x] Each disk's by-id name resolves to an Intel SSD of 745 GiB that `zpool status -P drone` lists, and to nothing else. Four names, four devices.
      2026-12-30: the pool's four `wwn` names are `sdq`, `sdr`, `sdo` and `sdn`, with the serials below, each 745.2G.
- [x] Owner: `sudo zpool destroy drone`, then per disk `wipefs -a`, `mkfs.xfs -L RUSTFS<n>`, mount, `chown rustfs:rustfs`, `chmod 0750`, unmount. The mount points are made first, `root`, `0000`.
      The block for him is written from the previous step's output, with whole by-id names.
      2026-12-30: done by the owner. The mount points are `root:root`, mode 0.
- [x] `lsblk -o NAME,SERIAL,FSTYPE,LABEL` shows four labels on four serials.
      2026-12-30: `RUSTFS0` `BTWL421602AP800RGN`, `RUSTFS1` `BTWL503001EB800RGN`, `RUSTFS2` `PHWL5034005A800RGN`, `RUSTFS3` `PHWL503400YV800RGN`, each 745.2G, xfs.

## Task 6: RustFS on the SSDs

- [x] Pull request, merged only once the four labels above exist: `mySystem.rustfs.disks` on the NAS; home-ops: the alert on the four mounts in place of `drone` in `ZfsUnexpectedPoolState`, and Gatus on `/health/ready`, internal address only.
      Gatus asks `rustfs.greyrock.io` until the switch.
      2026-12-30: nix-config#37, home-ops#98.
- [x] Deployed: `rc admin info disk` lists four disks online, the storage class is `EC:2`.
      2026-12-30: 4 of 4 online, parity 2, empty.
- [x] The trial directory `/var/lib/rustfs-trial` is deleted.
      2026-12-31, 08:20: deleted by the owner, together with `/run/rustfs-migration` and `/var/log/rustfs-migration`.
- [x] The group and `consoleAdmin` again, and the owner's login once more.
      2026-12-30: login good.
- [x] Owner unmounts one SSD: a test bucket reads and writes, the alert is pending; he mounts it again, `rc admin heal start` (refused until RustFS has noticed the disk: repeat it) ends without errors. The test bucket is deleted.
      2026-12-30: with `RUSTFS3` away, 20 MB written and read back, nothing below the empty mount point, `RustfsDiskMissing` pending. `rc admin info` went on listing four disks, so only the alert
      shows it. After the mount, the heal wrote the object the disk had missed within a minute.

## Task 7: Buckets, users, first copy

- [x] `scripts/rustfs-setup.sh`: ten buckets, eleven users with one policy each, credentials straight to the design's paths, with metadata; the quota and expiry of `kritika-cache`. Versioning stays off.
      `rc admin user ls` shows eleven and `migration-rustfs`. Each stored key works in its own bucket and is refused in another.
      2026-12-30: twelve users; own bucket 200, other bucket 403, for each; the two read-only keys get 403 on a write.
- [x] `migration-rustfs` on Garage, read-only on the seven buckets that are copied, at `kv/hosts/nas/garage-s3-migration-rustfs`; on RustFS at `kv/hosts/nas/rustfs-s3-migration`.
- [x] rclone on the NAS for `kopiur`, `cnpg`, `nextcloud`, `silo-assets`, `silo-private`, `niks3-cache`, `kritika-cache`: `rclone copy --metadata garage:<b> rustfs:<b>`. No restic bucket.
      2026-12-30: all seven copied in 12 minutes, exit code 0.
- [x] `rclone check --download` for each: every difference is an object changed since the copy. For `niks3-cache` also `Content-Encoding` on both sides (`rclone lsjson -R --metadata`), because `check` doesn't see it.
      2026-12-30: no object differed in content; missing were only 15 (`cnpg`), 81 (`kopiur`) and 24 (`niks3-cache`) written since the copy. `Content-Encoding` equal on all of `niks3-cache`.
- [x] A dry run of each consumer's calls against RustFS where one can be made without the consumer: niks3 (presigned put, batch delete), restic (`init`, `backup`, `check` into a scratch bucket), Kopia (`repository connect --readonly` on the copy), Barman (`barman-cloud-backup-list`).
      2026-12-30: niks3, restic, Kopia (424 snapshots, 40,293 objects verified) and Barman (netbox's backups listed) all worked with their own keys. restic used a scratch prefix.
- [x] Final pull requests reviewed and green, not merged. nix-config: `s3` from `garage.nix` to `rustfs.nix`, `docs/backup.md`. home-ops: the new paths in every ExternalSecret that names `cluster/garage-s3-*`,
      `offsite-sync`'s remotes, Gatus on `s3.greyrock.io`, the docs. From here nothing else is merged in either repository until task 9 is done.
      2026-12-30: [#38](https://github.com/greyrock-labs/nix-config/pull/38) and [home-ops #100](https://github.com/greyrock-labs/home-ops/pull/100).

## Task 8: The switch

**Needs the owner's go.** S3 consumers are down from 8.3 until task 9; the limit is 2 hours from 8.3. The sub-steps are the design's 8.1 to 8.7.

- [x] Before: free space on every database volume, the last good run of both mirrors, both pull requests still green on the current `main`.
      2026-12-30: volumes 8 to 32 % full; `offsite-sync` last good at 13:29, kopiur's replication at 05:13.
- [x] 8.1 Mirrors, `ClusterRepository/nas` and `kopiur-repository` suspended, the Kopia server at 0; no job of either and no Snapshot deletion left.
      17:49:21, all stopped.
- [x] 8.2 Nextcloud, Silo and niks3 at 0, with their Flux objects suspended; the restic timer off on both desktops, environment file moved away.
      17:49:21. The environment files stayed: Garage refused their keys from 8.3, and the timers were stopped.
- [x] 8.3 `garage bucket deny --read --write --owner` for every consumer's key. **Note the time.** `garage bucket info` shows only `migration-rustfs` and `garage-ui`.
      **17:49:26.** Only `migration-rustfs` and `garage-ui` left. A CrowdSec snapshot that had started at 17:49:00 was refused; a new one was taken in task 9.
- [x] 8.4 Per bucket: `rclone sync --metadata --dry-run`, read its deletions, the same without `--dry-run`, `rclone check`: 0 differences; `--download` for the objects this pass changed.
      17:53:01. Nothing to delete, 324 objects copied (39 `cnpg`, 241 `kopiur`, 44 `niks3-cache`), 0 differences in all seven buckets, content of the 324 equal.
- [x] 8.5 Versioning and the 7-day rule (`rc bucket lifecycle rule add … --noncurrent-expiry-days 7 --prefix ''`; without the empty prefix RustFS refuses it) on every bucket but `niks3-cache` and `kritika-cache`. `rc bucket version info` and `rc bucket lifecycle rule list` for each.
      17:53, with `scripts/rustfs-setup.sh protect`; both commands show it on the eight buckets.
- [x] 8.6 Merge both. The NAS builds without niks3, which works because only units and Caddy's file change. `sudo comin confirmation accept`. `s3.greyrock.io/health/ready` answers 200.
      Merged at 17:54, built at 17:55:21, confirmed at 17:56:45, `200` at **17:56:48**: S3 was away for 7 minutes 22 seconds.
- [x] 8.7 Not there after 2 hours. Before the merge: `garage bucket allow` with the recorded grants, start the consumers, stop. After it (home-ops has the new keys, the NAS did not switch), the
      grants are not enough, because Garage does not know those keys: revert both pull requests, `garage bucket allow`, wait until every ExternalSecret has Garage's key again, and
      start the consumers and mirrors only after a WAL upload (`pg_switch_wal()`, `ContinuousArchiving` true). Anything RustFS took meanwhile goes back first (design, "Going back").
      Not needed.

## Task 9: Each consumer, reading and writing

- [x] CloudNativePG: a WAL upload and a base backup of every database.
      2026-12-30: all nine archive, no WAL waiting; nine base backups `completed`.
- [x] kopiur: resumed; a snapshot, a restore into a scratch volume.
      2026-12-30: scheduled snapshots succeed. The Actual app's volume restored into a scratch volume, files identical.
- [x] Nextcloud: an upload, an old file. Silo: artwork at home and from outside; a write through the public name is refused.
      2026-12-30: three old files with the right size; a new 3 MB file read back identical. Silo's artwork 200 at home and through the external gateway, where a write and another bucket get 404.
- [x] niks3: a push from CI and a fetch by a host. Kritika: a review runs.
      2026-12-30: a fetch from the cache verified, and Kritika finished a review ([home-ops #101](https://github.com/greyrock-labs/home-ops/pull/101)). CI pushed the build of [#41](https://github.com/greyrock-labs/nix-config/pull/41) at 18:20; `nix store verify` on a host found content and signature of a pushed path right.
- [x] Both desktops: `/etc/restic/home.env` with the new key, a first backup, `restic check`, one file restored and compared. `restic-andys-desktop` has only its bucket and key.
      2026-12-30: `todds-workstation` done (11.3 GiB, `restic check --read-data-subset=2%` without errors, one restored file identical). `todds-desktop` done too (217.9 GiB of files, same check without errors, two restored files identical).
- [x] Time one restic prune, one kopiur maintenance and one WAL retention (bulk deletes, `rustfs/rustfs` issue 10775).
      2026-12-30: 5,000 small objects deleted in 5 seconds; kopiur's quick maintenance succeeded at 18:10.
      2026-12-31, the first night: 9 of 9 databases backed up at 02:00; retention (30 days) on `netbox-postgres` took 4.4 seconds. `niks3-gc` 7 seconds. kopiur's full maintenance succeeded at 03:38 (30.9 MB reclaimed),
      a quick one takes 10 seconds. Both desktops: a second snapshot, `restic forget --prune` within a second (nothing to remove yet), `restic check --read-data-subset=1%` without errors.
      RustFS logs `Scanner disk bucket scan failed` ("scanner directory changed during traversal") for `kopiur` about twice an hour: its usage scanner meets a directory that changes, and a later pass succeeds. No disk or heal errors.

## Task 10: Mirrors

- [x] `offsite-sync`: `rclone sync --dry-run` per bucket deletes and uploads only what changed since the last good run. Then resumed; a run ends well.
      2026-12-30: the dry run deleted nothing and copied 387 (`cnpg`) and 1 (`nextcloud`); the run after it ended well in 2 minutes 28 seconds.
- [x] kopiur: blob names in RustFS and B2 compared. B2 has nothing RustFS lacks, apart from blobs deleted since the last run. Only then resumed; a run ends well (about 31 GiB again).
      2026-12-30: B2 had nothing RustFS lacks and missed 5,454 objects. Resumed at 18:04; the run ended well at 20:17 (31.5 GiB, everything sent again).
      2026-12-31: the scheduled runs ended well too, `offsite-sync` in 3 minutes 40 seconds (no errors; a dry run after it deletes nothing) and kopiur at 05:06. B2 has nothing RustFS lacks, and lacks only blobs written after 05:02.

## Task 11: Clean-up

**Needs the owner's go. No way back after it.** First: every consumer good, one nightly run of each backup and mirror good.

- [x] nix-config: `garage.nix`, `garage-ui.nix`, `pkgs/garage-ui`, `garage_2` in `nixos/home/packages.nix`, `tank/garage`, rclone in `rustfs.nix`, the Renovate and docs entries. No live Garage configuration is left; `git grep -i garage` finds history, the old package inventory and the VM test's check that old Garage datasets are not mounted.
      2026-12-31: merged as `47d4eef` (pull request 41) and running on the NAS (`comin status`: deployment succeeded). `garage` and `garage-ui` inactive, no failed unit, `s3.greyrock.io/health/ready` 200, `garage.greyrock.io` gone from DNS.
- [x] home-ops: the OIDC client, PushSecret, garage-ui's path in the NAS's list in `nixos_hosts.yaml` and what the docs say of Garage as running. Old measurements stay, and so do `garage-iotawatt` and Home Assistant's garage: they are a room.
      2026-12-31: merged as `38f37c6` (home-ops pull request 102). Flux removed the client and the PushSecret; no Kustomization or HelmRelease is failing. The owner applied the policies (`scripts/openbao/apply.py policies`).
- [x] Owner: `sudo zfs destroy -r tank/garage`. With it go all of Garage's keys.
      2026-12-31, 08:20: done (`zpool history tank`), 305 GB. Below `tank`, `zfs list` shows only `tank/apps` and `tank/media`; the mount points, garage-ui's state and both rendered secret files are deleted too.
- [x] Before the merge: `migration-rustfs` removed on RustFS, its key refused, `kv/hosts/nas/rustfs-s3-migration` soft-deleted.
      2026-12-31: user and policy removed; the key listed `cnpg` before and gets 403 `InvalidAccessKeyId` after.
- [x] Only once the NAS runs the generation without Garage (until then its agents read them, also after a reboot), soft-deleted: `kv/hosts/nas/garage`, `garage-ui-admin-token`, `garage-s3-garage-ui`, `garage-s3-migration-rustfs`,
      `kv/cluster/garage-s3-*`, `kv/workstation/garage-s3-*`; `kv/cluster-push/pocket-id-garage-ui` by the owner. Everything that read them is healthy.
      2026-12-31: Garage's 15 paths soft-deleted after the deployment; the owner soft-deleted `kv/cluster-push/pocket-id-garage-ui`, a sixteenth. 9 of 9 databases archive, no ExternalSecret or PushSecret is failing.
- [x] `groups/garage-admins.yaml` in `pocket-id-provision`, on the owner's go.
      2026-12-31: approved by the owner and merged (`5a37aed`); the group is gone from the cluster.
- [x] What stays true moves from the design and this plan to `docs/servers/nas.md` and home-ops `docs/nas/README.md`; the open-plan mentions in `AGENTS.md` and `docs/README.md` go.
      2026-12-31: in the pull requests above.
