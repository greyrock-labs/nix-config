# Scheduled /home backup

Nix generations roll back the system but not `/home`, and the system disk has no snapshots. Each machine backs
`/home` up to the NAS once a day with restic (`nixos/modules/backup.nix`, trait `homeBackup`). The NAS address and
the bucket's URL are not recorded here.

## What it does

- **Where to.** A restic repository in the machine's own bucket on the NAS, at `s3.greyrock.io`. One bucket, one S3 key
  pair and one restic password per machine; nothing is shared between machines. The buckets are on RustFS
  ([design](servers/nas-rustfs.md)); they started empty there, so the history begins at the switch from Garage.
- **When.** Daily (`OnCalendar=daily`, up to an hour of random delay). A run missed while the machine was off happens
  at the next boot (`Persistent=true`). It runs at the lowest CPU and disk priority.
- **What.** All of `/home`, except regenerable or synced data: `.cache`, Steam, the trash, `.rustup`,
  `.cargo/registry`, `.nuget`, `go`, mise's installed tools, `Documents` and `Downloads` (Nextcloud holds them), and
  any directory with a `CACHEDIR.TAG`. Game files stay in, though the launchers could download them again: the
  bucket is on the NAS's main pool, which has ample room, and a restore then needs no download. On the desktop the
  backup holds about 207G of the 226G home directory, 184G of it FFXIV (measured with `du`, 2026-12-20). A host adds its own patterns in `mySystem.backup.home.extraExclude`.
- **Leaving a folder out.** Put an empty file named `.do-not-backup` in it (`touch <folder>/.do-not-backup`): the next run
  skips everything in that folder except the marker. Delete the file to back the folder up again. No rebuild is needed.
- **Retention.** 7 daily, 4 weekly and 6 monthly snapshots (`restic forget --prune` after each backup).
- **Check.** After each run `restic check --read-data-subset=1%` reads back a random 1% of the stored data, so a
  damaged repository fails the unit.
- **Secrets.** `/etc/restic/home.env`, owned by root with mode 600, holds `RESTIC_REPOSITORY`, `RESTIC_PASSWORD`,
  `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`. It is written once from the machine's two items in the owner's 1Password, vault Infrastructure (table below:
  one holds the repository URL and the restic password, the other the S3 key that RustFS issued), the same way as
  `/etc/ssh/agent-auth-keys` ([install](migration/install.md#4-after-the-first-boot)), because the backup runs as
  root and the user's `home-secrets-sync` writes only the user's files. Until the file exists the unit fails at each
  run (`systemctl --failed` lists it).

| Machine | Bucket | Repository URL and password | S3 key |
| --- | --- | --- | --- |
| andys-desktop (not installed yet) | `restic-andys-desktop` | `restic-andys-desktop` | `rustfs-s3-restic-andys-desktop` |
| todds-desktop | `restic-todds-desktop` | `restic-todds-desktop` | `rustfs-s3-restic-todds-desktop` |
| todds-workstation | `restic-todds-workstation` | `restic-todds-workstation` | `rustfs-s3-restic-todds-workstation` |

A machine whose S3 key changed, as at the switch from Garage to RustFS, keeps its restic password: write `/etc/restic/home.env` again with step 4 below, then do
step 5. Until then the unit goes on with the old key and fails.

The fields are `repository` and `password` in the first item, `access_key_id` and `secret_access_key` in the second. The first
item is never deleted, because the restic password is in it.

No off-site copy of these buckets, by the owner's decision (2026-12-20), unlike the cluster's buckets, which home-ops
mirrors to Backblaze B2. Not done: a failed run is only visible as a failed unit, with no alert.

## Setting up a machine

Every machine gets its own bucket, S3 key, restic password and 1Password items, named after the machine (table above);
nothing is copied from another machine. The commands set `m` to the machine's name first, so they are the same for
every machine.

1. In this repository, turn the trait on in the host's `nixos/hosts/<host>/default.nix` (`mySystem.traits.homeBackup =
   true;`), add the machine to the table above, and merge it through a pull request. A host that needs more
   exclusions sets `mySystem.backup.home.extraExclude`.
2. In the same pull request, add `restic-<machine>` to `consumers` in `scripts/rustfs-setup.sh`, and record the key in the table of home-ops
   `docs/nas/README.md`.
3. Owner, in a checkout of this repository: create the bucket and a user that can use only that bucket. The script stores the new key in
   1Password with its record, prints no secret and touches no other consumer. RustFS's root key is in a sops file, which the
   owner's age key opens:

   ```fish
   set m todds-workstation
   begin
       set -lx SOPS_AGE_KEY (op document get "sops - owner age key" | string collect)
       and set -l a (nix shell nixpkgs#sops -c sops decrypt --extract '["access_key"]' secrets/nas/rustfs.yaml)
       and set -l b (nix shell nixpkgs#sops -c sops decrypt --extract '["secret_key"]' secrets/nas/rustfs.yaml)
       and set -e SOPS_AGE_KEY
       and set -lx RC_HOST_root https://$a:$b@rustfs.greyrock.io
       and nix shell nixpkgs#rustfs-cli nixpkgs#jq nixpkgs#openssl nixpkgs#curl -c scripts/rustfs-setup.sh create restic-$m
       and nix shell nixpkgs#rustfs-cli nixpkgs#jq -c scripts/rustfs-setup.sh protect restic-$m
       or echo 'FAILED: stop here'
   end
   ```

   The agent cannot do this step: it opens neither that file nor the vault Infrastructure.

   Then the restic password, **once per machine**: a second item of the same name makes both unreadable by name. All three machines in the table have
   theirs, andys-desktop too, so this is only for a new one:

   ```fish
   set m <machine>
   nix shell nixpkgs#openssl -c openssl rand -hex 32 | jq -R --arg m $m '{title: "restic-\($m)", category: "SERVER", fields: [
       {label: "repository", type: "CONCEALED", value: "s3:https://s3.greyrock.io/restic-\($m)"}, {label: "password", type: "CONCEALED", value: .}]}' | op item create --vault Infrastructure --format json - >/dev/null
   ```

4. Owner, on the machine: write the environment file. This works before or after the configuration is applied. A failed
   1Password lookup leaves an existing file as it is; the `stat` should show `root 600` and a size above zero:

   ```fish
   set m todds-workstation; set p op://Infrastructure/restic-$m; set k op://Infrastructure/rustfs-s3-restic-$m
   begin
       set -l lines (printf '%s\n' "RESTIC_REPOSITORY={{ $p/repository }}" "RESTIC_PASSWORD={{ $p/password }}" "AWS_ACCESS_KEY_ID={{ $k/access_key_id }}" "AWS_SECRET_ACCESS_KEY={{ $k/secret_access_key }}" | op inject)
       and printf '%s\n' $lines | sudo install -D -m 600 -o root -g root /dev/stdin /etc/restic/home.env
       and sudo stat -c '%U %a %s' /etc/restic/home.env
       or echo 'FAILED: home.env not written'
   end
   ```

   On andys-desktop the 1Password app is Andy's. Run it for that machine on one of your own desktops, with
   `| ssh andys-desktop.internal.greyrock.io sudo install …` in place of `| sudo install …`, and the `stat` over SSH too (not tried yet).

5. Apply the merged configuration (with the comin trait it arrives within minutes of the merge; `comin status` shows
   the deployed commit), then run the first backup instead of waiting for the timer, and follow it. It
   creates the repository and uploads everything once, so it takes hours; later runs upload only changes:

   ```fish
   sudo systemctl start --no-block restic-backups-home; journalctl -fu restic-backups-home
   ```

6. Restore test: when the unit has finished (`systemctl status restic-backups-home` shows `status=0/SUCCESS`), list
   the snapshots and restore one directory to a scratch place, then compare it with the live one:

   ```fish
   sudo restic-home snapshots; sudo restic-home restore latest --target /tmp/restore-test --include /home/todd/.config/fish; sudo diff -r /tmp/restore-test/home/todd/.config/fish ~/.config/fish; and echo RESTORE MATCH; sudo rm -rf /tmp/restore-test
   ```

   Record the result in the [status list](migration/README.md#status).

## Stopping it

To keep the backup from running, for example while its bucket is copied, stop the timer and move the environment file away.
Without the file the unit cannot start, whatever starts it: the timer, a reboot or a comin deployment, which can start the
timer again.

```fish
sudo systemctl stop restic-backups-home.timer; sudo mv /etc/restic/home.env /etc/restic/home.env.off
```

Put the file back before `sudo systemctl start restic-backups-home.timer`.

## Restoring

`restic-home` is restic with the machine's repository and credentials (it reads `/etc/restic/home.env`, so it runs
with `sudo`). `sudo restic-home snapshots` lists the snapshots; `sudo restic-home restore <snapshot> --target <dir>
--include <path>` restores a path below `<dir>`, keeping ownership and modes. Restore to a scratch directory and copy
back what is needed, rather than over the live home directory.
