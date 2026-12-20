# Scheduled /home backup

Nix generations roll back the system but not `/home`, and the system disk has no snapshots. Each machine backs
`/home` up to the NAS once a day with restic (`nixos/modules/backup.nix`, trait `homeBackup`). The NAS address and
the bucket's URL are not recorded here.

## What it does

- **Where to.** A restic repository in the machine's own bucket on the NAS's S3 service, the same service that holds
  the cluster's backups. One bucket, one S3 key pair and one restic password per machine; nothing is shared between
  machines.
- **When.** Daily (`OnCalendar=daily`, up to an hour of random delay). A run missed while the machine was off happens
  at the next boot (`Persistent=true`). It runs at the lowest CPU and disk priority.
- **What.** All of `/home`, except regenerable or synced data: `.cache`, Steam, the trash, `.rustup`,
  `.cargo/registry`, `.nuget`, `go`, mise's installed tools, `Documents` and `Downloads` (Nextcloud holds them), and
  any directory with a `CACHEDIR.TAG`. Game files stay in, though the launchers could download them again: the
  bucket is on the NAS's main pool, which has ample room, and a restore then needs no download. On the desktop the
  backup holds about 207G of the 226G home directory, 184G of it FFXIV (measured with `du`, 2026-12-20). A host adds its own patterns in `mySystem.backup.home.extraExclude`.
- **Retention.** 7 daily, 4 weekly and 6 monthly snapshots (`restic forget --prune` after each backup).
- **Check.** After each run `restic check --read-data-subset=1%` reads back a random 1% of the stored data, so a
  damaged repository fails the unit.
- **Secrets.** `/etc/restic/home.env`, owned by root with mode 600, holds `RESTIC_REPOSITORY`, `RESTIC_PASSWORD`,
  `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`. It is written once from the machine's OpenBao path, the same way as
  `/etc/ssh/agent-auth-keys` ([install](migration/install.md#4-after-the-first-boot)), because the backup runs as
  root and the user's `home-secrets-sync` writes only the user's files. Until the file exists the unit fails at each
  run (`systemctl --failed` lists it).

| Machine | Bucket | OpenBao path |
| --- | --- | --- |
| todds-desktop | `restic-todds-desktop` | `kv/workstation/backup-todds-desktop` |
| todds-workstation | `restic-todds-workstation` | `kv/workstation/backup-todds-workstation` (when its host exists) |

No off-site copy of these buckets, by the owner's decision (2026-12-20), unlike the cluster's buckets, which home-ops
mirrors to Cloudflare R2. Not done: a failed run is only visible as a failed unit, with no alert.

## Setting up a machine

Every machine gets its own bucket, S3 key, restic password and OpenBao path, named after the machine (table above);
nothing is copied from another machine. The commands set `m` to the machine's name first, so they are the same for
every machine; `<s3 endpoint>` is the S3 service's HTTPS address.

1. In this repository, turn the trait on in the host's `nixos/hosts/<host>/default.nix` (`mySystem.traits.homeBackup =
   true;`), add the machine to the table above, and merge it through a pull request. A host that needs more
   exclusions sets `mySystem.backup.home.extraExclude`.
2. Owner, in the TrueNAS UI: create the bucket `restic-<machine>` and an S3 user whose key can use only that bucket,
   the same way as the cluster's `kopiur` and `cnpg` buckets.
3. Owner, with your OpenBao login: store the credentials. The keys are typed at the prompts, so they stay out of the
   shell history, and the restic password is generated:

   ```fish
   set m todds-workstation; read -s -P 'S3 access key: ' ak; read -s -P 'S3 secret key: ' sk; bao kv put kv/workstation/backup-$m repository=s3:https://<s3 endpoint>/restic-$m password=(head -c 32 /dev/urandom | od -An -tx1 | string join '' | string replace -a ' ' '') aws_access_key_id=$ak aws_secret_access_key=$sk; set -e ak sk
   bao kv get -format=json kv/workstation/backup-$m | jq -c '.data.data | keys'
   ```

   The second line should list `aws_access_key_id`, `aws_secret_access_key`, `password` and `repository`.
4. Owner, on the machine: write the environment file. This works before or after the configuration is applied; the
   `stat` should show `root 600` and a size above zero:

   ```fish
   set m todds-workstation; set p kv/workstation/backup-$m; begin; echo RESTIC_REPOSITORY=(bao kv get -field=repository $p); echo RESTIC_PASSWORD=(bao kv get -field=password $p); echo AWS_ACCESS_KEY_ID=(bao kv get -field=aws_access_key_id $p); echo AWS_SECRET_ACCESS_KEY=(bao kv get -field=aws_secret_access_key $p); end | sudo install -D -m 600 -o root -g root /dev/stdin /etc/restic/home.env; sudo stat -c '%U %a %s' /etc/restic/home.env
   ```

5. Apply the merged configuration (with the autoUpgrade trait it arrives within the hour; `sudo systemctl start
   nixos-upgrade` applies it at once), then run the first backup instead of waiting for the timer, and follow it. It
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

## Restoring

`restic-home` is restic with the machine's repository and credentials (it reads `/etc/restic/home.env`, so it runs
with `sudo`). `sudo restic-home snapshots` lists the snapshots; `sudo restic-home restore <snapshot> --target <dir>
--include <path>` restores a path below `<dir>`, keeping ownership and modes. Restore to a scratch directory and copy
back what is needed, rather than over the live home directory.
