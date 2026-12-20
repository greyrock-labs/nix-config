# Backup and restore

What is copied off the desktop before its disk is wiped, how, and how to get it back. The NAS is
the destination; its address and the owner's directory on it are not recorded here.

## What is backed up

Two tar archives, compressed with zstd, built on the desktop in `~/.cache/backup/`, each with a
`.sha256` file that records the hash of the local file:

| Archive | Contents | Size |
| --- | --- | --- |
| `cachy-home-2026-12-19.tar.zst` | the whole home directory except the exclusions below, with ownership, modes, extended attributes and ACLs | 174 GB (221 GB unpacked) |
| `cachy-extras-2026-12-19.tar.zst` | `~/nixos-migration/` (package lists, enabled units, kernel command line, fstab, the OpenRGB resume unit, a copy of the CoolerControl config) and three FFXIV benchmark wine prefixes | 326 MB |
| `cachy-ffxiv-2026-12-20.tar.zst` | an update for the FFXIV data: the 973 files under `~/.local/share/dev.goats.xivlauncher` that changed after the home archive was made (launcher and Dalamud settings, plugin configurations, the wine prefix registry and user files, logs); no game files changed | 1.1 GB |

Excluded from the home archive:

- `Documents` and `Downloads`: synced by Nextcloud (the owner confirmed they are complete).
- Steam (`~/.local/share/Steam`, 86 GB, only re-downloadable games).
- Regenerable data: `~/.cache`, `~/.rustup`, `~/.nuget`, `~/go`, the benchmark prefixes (saved in
  the extras archive instead).

Not in the archives because they live outside the home directory: `/etc` files written by the
dotfiles scripts, which are reproduced from the flake, and the CoolerControl files, which are in
the extras archive. The TLS key and credentials of the CoolerControl daemon are regenerated.

## Transfer

The owner runs these (they need his SSH login to the NAS; the NAS user cannot keep file
ownership, so restored files are owned by the NAS user until changed). `<nas>` is the NAS
hostname.

```fish
rsync -aH --partial --info=progress2 ~/.cache/backup/cachy-home-2026-12-19.tar.zst ~/.cache/backup/cachy-home-2026-12-19.tar.zst.sha256 <nas>:cachy-backup/
rsync -aH --partial --info=progress2 ~/.cache/backup/cachy-extras-2026-12-19.tar.zst ~/.cache/backup/cachy-extras-2026-12-19.tar.zst.sha256 <nas>:cachy-backup/
rsync -aH --partial --info=progress2 ~/.cache/backup/cachy-ffxiv-2026-12-20.tar.zst ~/.cache/backup/cachy-ffxiv-2026-12-20.tar.zst.sha256 <nas>:cachy-backup/
```

The checksum files record the local path, so compare hashes instead of using `sha256sum -c`:

```fish
for n in home-2026-12-19 extras-2026-12-19 ffxiv-2026-12-20; set a (ssh <nas> sha256sum cachy-backup/cachy-$n.tar.zst | cut -d' ' -f1); set b (cut -d' ' -f1 ~/.cache/backup/cachy-$n.tar.zst.sha256); test "$a" = "$b"; and echo $n MATCH; or echo $n MISMATCH; end
```

Record the result in [the status list](README.md#status) before any disk is wiped.

## Restore

1. After the first login on the new system, copy the archives from the NAS to a disk with enough
   free space (the home archive unpacks to about 221 GB).
2. List before extracting: `tar -I zstd -tf cachy-home-2026-12-19.tar.zst | head`. Paths are
   relative to `/home` and start with the user name.
3. Extract everything as the same user, from `/home`, keeping ownership and attributes:
   `sudo tar --xattrs --acls -I zstd -xpf cachy-home-2026-12-19.tar.zst -C /home`. A single path
   works the same way by naming it after the archive.
4. Restore the FFXIV data (`~/.local/share/dev.goats.xivlauncher`) before the first launch of
   the launcher; see [ffxiv](ffxiv.md). Extract the FFXIV update archive over it afterwards, the same way as
   the home archive, so its newer files win.
5. The archive holds config files that home-manager also manages (fish, git, VS Code and others). Extraction puts
   plain files where home-manager placed links to the store. Nothing breaks: the next rebuild renames the file in
   the way to `<name>.pre-nix` and links its own, so apply the flake once more after the restore and compare any
   `.pre-nix` file with the managed one if a setting seems lost. Only regular files are renamed: a symlink in the
   way that points outside the Nix store stops the activation (`Existing file '…' would be clobbered`, and
   `home-manager-todd.service` fails). On the desktop (2026-12-20) the only one was the link
   `~/.config/systemd/user/graphical-session.target.wants/openrgb.service` that `systemctl --user enable` made on
   CachyOS; delete such a link (home-manager makes its own) and run `sudo systemctl restart home-manager-todd`.
6. The extras archive holds reference copies. Do not copy `/etc/coolercontrol` files over a
   running daemon; declare them in the flake.
