# Scheduled /home backup

Nix generations roll back the system but not `/home`, and the system disk has no snapshots. Each machine backs
`/home` up to the NAS once a day with restic (`nixos/modules/backup.nix`, trait `homeBackup`). The NAS address and
the bucket's URL are not recorded here.

## What it does

- **Where to.** A restic repository in the machine's own bucket on the NAS, at `s3.greyrock.io`. One bucket, one S3 key
  pair and one restic password per machine; nothing is shared between machines. Both buckets are on Garage since
  2026-12-23 ([nas](servers/nas.md#moving-the-buckets)).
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
  `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`. It is written once from the machine's two OpenBao paths (table below:
  one holds the repository URL and the restic password, the other the S3 key that Garage issued), the same way as
  `/etc/ssh/agent-auth-keys` ([install](migration/install.md#4-after-the-first-boot)), because the backup runs as
  root and the user's `home-secrets-sync` writes only the user's files. Until the file exists the unit fails at each
  run (`systemctl --failed` lists it).

| Machine | Bucket | Repository URL and password | S3 key |
| --- | --- | --- | --- |
| andys-desktop (not installed yet) | `restic-andys-desktop` | `kv/workstation/backup-andys-desktop` | `kv/workstation/garage-s3-restic-andys-desktop` |
| todds-desktop | `restic-todds-desktop` | `kv/workstation/backup-todds-desktop` | `kv/workstation/garage-s3-restic-todds-desktop` |
| todds-workstation | `restic-todds-workstation` | `kv/workstation/backup-todds-workstation` | `kv/workstation/garage-s3-restic-todds-workstation` |

The fields are `repository` and `password` in the first path, `access_key_id` and `secret_access_key` in the second. The first
path is never deleted, because the restic password is in it.

No off-site copy of these buckets, by the owner's decision (2026-12-20), unlike the cluster's buckets, which home-ops
mirrors to Backblaze B2. Not done: a failed run is only visible as a failed unit, with no alert.

## Setting up a machine

Every machine gets its own bucket, S3 key, restic password and OpenBao paths, named after the machine (table above);
nothing is copied from another machine. The commands set `m` to the machine's name first, so they are the same for
every machine.

1. In this repository, turn the trait on in the host's `nixos/hosts/<host>/default.nix` (`mySystem.traits.homeBackup =
   true;`), add the machine to the table above, and merge it through a pull request. A host that needs more
   exclusions sets `mySystem.backup.home.extraExclude`.
2. Owner, on the NAS (or the agent, see below): create the bucket and a key that can use only that bucket. `key create` prints the secret once, for step 3.

   ```sh
   m=todds-workstation
   sudo garage bucket create restic-$m
   sudo garage key create restic-$m
   sudo garage bucket allow --read --write --key restic-$m restic-$m
   ```

3. Owner, with your OpenBao login: store the credentials. The key is typed at the prompts, so it stays out of the
   shell history, and the restic password is generated. Record the key in the tables of [nas](servers/nas.md#garages-setup) and home-ops `docs/nas/README.md`:

   ```fish
   set m todds-workstation; read -s -P 'S3 access key: ' ak; read -s -P 'S3 secret key: ' sk; bao kv put kv/workstation/garage-s3-restic-$m access_key_id=$ak secret_access_key=$sk; set -e ak sk
   bao kv metadata put -custom-metadata=issuer='Garage on nas' -custom-metadata=name=restic-$m -custom-metadata=used_by="$m: restic" kv/workstation/garage-s3-restic-$m
   bao kv put kv/workstation/backup-$m repository=s3:https://s3.greyrock.io/restic-$m password=(head -c 32 /dev/urandom | od -An -tx1 | string join '' | string replace -a ' ' '')
   ```

   When the owner asked the agent for the credential, the agent does steps 2 and 3 itself, but not with these blocks, because
   `key create` would print the secret into its transcript:

   - It uses its own AppRole token as `BAO_TOKEN`, never `bao-login` or the owner's token, and first checks with `bao token capabilities`
     that it may write both paths and their metadata. If not, both steps are the owner's.
   - One shell command captures the output of `key create`, parses it and sends the values to `bao kv put <path> -` as JSON on stdin.
     Nothing secret is printed, logged or passed as an argument, and the same goes for the restic password.

4. Owner, or the agent for an approved task, on the machine: write the environment file. This works before or after the configuration is applied. A failed
   OpenBao lookup leaves an existing file as it is; the `stat` should show `root 600` and a size above zero:

   ```fish
   set m todds-workstation; set p kv/workstation/backup-$m; set k kv/workstation/garage-s3-restic-$m
   begin
       set -l url (bao kv get -field=repository $p); and set -l pw (bao kv get -field=password $p)
       and set -l ak (bao kv get -field=access_key_id $k); and set -l sk (bao kv get -field=secret_access_key $k)
       and printf '%s\n' RESTIC_REPOSITORY=$url RESTIC_PASSWORD=$pw AWS_ACCESS_KEY_ID=$ak AWS_SECRET_ACCESS_KEY=$sk | sudo install -D -m 600 -o root -g root /dev/stdin /etc/restic/home.env
       and sudo stat -c '%U %a %s' /etc/restic/home.env
       or echo 'FAILED: home.env not written'
   end
   ```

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

Put the file back (or write it again, step 4) before `sudo systemctl start restic-backups-home.timer`.

## Restoring

`restic-home` is restic with the machine's repository and credentials (it reads `/etc/restic/home.env`, so it runs
with `sudo`). `sudo restic-home snapshots` lists the snapshots; `sudo restic-home restore <snapshot> --target <dir>
--include <path>` restores a path below `<dir>`, keeping ownership and modes. Restore to a scratch directory and copy
back what is needed, rather than over the live home directory.
