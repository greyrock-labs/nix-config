# Install

How the desktop is installed from this flake. **These commands wipe the system disk. The owner runs
them; an agent never does** (`AGENTS.md`). The backup must be verified first (status list in
[README.md](README.md#status)).

## What gets written

[`nixos/hosts/desktop/disko.nix`](../../nixos/hosts/desktop/disko.nix) declares the 2 TB Samsung 990 PRO:
a 4 GB EFI partition mounted at `/boot` and one btrfs volume labelled `nixos` with the subvolumes
`@` (`/`), `@home`, `@nix` and `@log` (`/var/log`), mounted with `compress=zstd:1,noatime`. Swap is zram,
no partition. The disk is named by its stable by-id path; the machine's other NVMe disk (the 4 TB Windows
disk) is not mentioned anywhere in the layout, and the `nvme0n1`/`nvme1n1` names can swap between boots, so
check the disk by serial number (below), never by that name.

## Before you start

- [ ] Backup verified and recorded in the status list.
- [ ] Secure Boot is off in the firmware.
- [ ] The installer: a NixOS netboot image (current release) booted over PXE. It runs from RAM, so nothing on either
  disk is touched until step 2, and the network is already up. From the installer, the cache must answer:
  `curl -s https://niks3.greyrock.io/nix-cache-info` prints `StoreDir: /nix/store` (checked from the LAN on
  2026-12-20).
- [ ] `stateVersion`: set `system.stateVersion` in `nixos/hosts/desktop/default.nix` (and
  `home.stateVersion` in `nixos/home/default.nix`) to the release of the installer you booted, in a PR,
  before you install. It is set once and never changed afterwards.

## 1. Check the disk

In the installer, confirm which disk is which. The by-id name in `disko.nix` must point at the 2 TB disk,
which must have no Windows partitions on it:

```sh
lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE
ls -l /dev/disk/by-id/ | grep S7KHNJ0L109592Y
```

The serial in the second command is the one in `disko.nix`. Both must name the 2 TB drive (`SIZE` 1.8T,
`FSTYPE` of its partitions `vfat` and `btrfs`). Stop if the 4 TB drive, or a disk with `ntfs` partitions,
shows that serial.

## 2. Partition, format and mount

Run from a checkout of this repository (clone `https://git.greyrock.io/greyrock-labs/nix-config`). Build the
script from the locked disko, the one CI builds, then run it:

```sh
nix --extra-experimental-features 'nix-command flakes' build --no-link --print-out-paths \
  .#nixosConfigurations.desktop.config.system.build.diskoScript
sudo <the printed path>
```

It destroys, formats and mounts the disk under `/mnt`. Check with `findmnt -R /mnt`.

## 3. Install

The installer's Nix knows only `cache.nixos.org`; the cache of this repository is configured for the installed
system, not for the installer. Pass it on the command line, or the install compiles what only the cache has (Bambu
Studio takes about 40 minutes and its build directory would fill the installer's RAM):

```sh
. scripts/cache.env   # NIKS3_URL and CACHE_PUBLIC_KEY, the values the hosts use
sudo nixos-install --flake .#desktop --no-root-passwd \
  --option extra-substituters "$NIKS3_URL" --option extra-trusted-public-keys "$CACHE_PUBLIC_KEY"
sudo nixos-enter --root /mnt -c 'passwd todd'
```

The user has no password until you set it here; secrets are not in the repository
([decisions](decisions.md#open)). Reboot into the new system.

## 4. After the first boot

1. Restore the data: [Restore](backup-and-restore.md#restore). Do the FFXIV data before the first launch of
   the launcher ([ffxiv](ffxiv.md)).
2. Enrol a fingerprint: `fprintd-enroll`.
   Install the sudo approval key (root-owned on purpose: a file the user can write would let any process of the user
   approve sudo). Until it exists, sudo takes the fingerprint or the password:
   `bao kv get -field=ssh_public_key kv/workstation/dotfiles-private | sudo install -D -m 644 -o root -g root /dev/stdin /etc/ssh/agent-auth-keys`.
3. Test what could not be tested before, and tick it in the [status list](README.md#status) with the result:
   sudo and polkit with the fingerprint; the `it87` fan sensors in CoolerControl; OpenRGB after a suspend and
   resume; time servers from the DHCP lease (`timedatectl timesync-status`); NVIDIA (`nvidia-smi`) and a Plasma
   Wayland session; FFXIV launches and logs in.
4. Put anything the UI changed in CoolerControl back into `nixos/hosts/desktop/coolercontrol/` (the daemon
   rewrites its own files).
