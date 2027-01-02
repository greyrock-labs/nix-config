# Install

How a machine is installed from this flake (the desktop was installed this way on 2026-12-20; the workstation is
next). **These commands wipe the system disk.** The owner runs them, or asks an agent to run them over SSH in the
installer ([below](#an-agent-runs-the-install)); an agent never starts an install on its own, and before step 2 it
shows the owner the disk check and waits for a go (`AGENTS.md`). The backup must be verified first (status list in
[README.md](README.md#status)).

## What gets written

Each host's `disko.nix` declares its system disk: an EFI partition mounted at `/boot` (4 GB on the desktops, 1 GB on
tailscale-exit-01) and one ext4 volume
labelled `nixos` mounted at `/` with `noatime` (`/home` and `/nix` are directories on it). On the desktops that volume is inside
LUKS2, opened as `cryptroot` by the TPM ([disk encryption](disk-encryption.md)); a reinstall asks for a passphrase and needs the TPM enrolled again. Swap is zram, no
partition. The disk is named by its stable by-id path, so check it by serial number (below), never by its
`nvmeXn1` name.

| Host (`<host>` below) | System disk | Serial | Size in `lsblk` | Other disks |
| --- | --- | --- | --- | --- |
| `andys-desktop` | not known yet: `disko.nix` holds a placeholder that names no disk | | | fill in the by-id path first, see the open items in the [status](README.md#status) |
| `todds-desktop` | 2 TB Samsung 990 PRO | `S7KHNJ0L109592Y` | 1.8T | a 4 TB NVMe with Windows (`ntfs`), never in the layout; the `nvme0n1`/`nvme1n1` names can swap between boots |
| `todds-workstation` | 1 TB WD_BLACK SN770 | `22472N801099` | 931.5G | none |
| `tailscale-exit-01` | 1 TB WD_BLACK SN770 | `24101J810574` | 931.5G | none (installed with nixos-anywhere: [servers](../servers/README.md#install-step-10)) |

## Before you start

- [ ] Backup verified and recorded in the status list (the workstation's: [backup and restore](backup-and-restore.md#the-workstation)).
- [ ] Secure Boot is off in the firmware.
- [ ] The installer: a NixOS netboot image (current release) booted over PXE. It runs from RAM, so nothing on either
  disk is touched until step 2, and the network is already up. From the installer, the cache must answer:
  `curl -s https://niks3.greyrock.io/nix-cache-info` prints `StoreDir: /nix/store` (checked from the LAN on
  2026-12-20).
- [ ] `stateVersion` is `26.11` in `nixos/hosts/<host>/default.nix` and `nixos/home/default.nix`
  ([decisions](decisions.md#open)). Do not change it.
- [ ] The firmware's boot order: if the network comes first, the machine returns to the installer after the first
  reboot. The check is in step 3.

## An agent runs the install

The stock netboot installer runs `sshd`, but nobody can log in until a password is set (the NixOS installer
profile). The owner, at the machine's console in the installer:

```sh
passwd
ip -br a
```

Then, from the desktop, the owner authorizes the agent's own key (tank's public key, as on the other hosts) for the
installer's `nixos` user; it asks once for the password just set:

```fish
echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINaMMh3f/APgNfSLgM3t88oUjdETyzAS0URimpGno7Hd tank@workstation" | ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null nixos@<installer address> 'install -d -m 700 ~/.ssh; cat >> ~/.ssh/authorized_keys'
```

The agent logs in as `nixos` with that key and runs steps 0 to 3; the installer lives in RAM, so the key and the
password are gone at the reboot. The user password of the installed system (`passwd todd` in step 3) is the owner's
to type, at the console or in the same session.

## 0. Log in and get the repository

The netboot image logs in as the user `nixos`, which is in `wheel` with passwordless `sudo` (root has no password
either). It has `curl`, `rsync`, `parted` and `efibootmgr`, but not `git`, which only the ISO ships. Check the
network and the cache, then clone with the `git` from nixpkgs:

```sh
curl -s https://niks3.greyrock.io/nix-cache-info
nix --extra-experimental-features 'nix-command flakes' shell nixpkgs#git --command \
  git clone https://github.com/greyrock-labs/nix-config
cd nix-config
```

The first command must print `StoreDir: /nix/store`. Every later command runs from this directory.

## 1. Check the disk

In the installer, confirm which disk is which. The by-id name in `disko.nix` must point at the system disk in the
table above, which must have no Windows partitions on it:

```sh
lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE
ls -l /dev/disk/by-id/ | grep <serial>
```

Both must name the disk with the table's size, its partitions `vfat` and `btrfs` on the old system (`ext4`, or `crypto_LUKS` on the desktops, once
reinstalled). Stop if another disk, or a disk with `ntfs` partitions, shows that serial.

## 2. Partition, format and mount

Run from the checkout of step 0. Build the script from the locked disko, the one CI builds, then run it:

```sh
nix --extra-experimental-features 'nix-command flakes' build --no-link --print-out-paths \
  .#nixosConfigurations.<host>.config.system.build.diskoScript
sudo <the printed path>
```

It destroys, formats and mounts the disk under `/mnt`; on a desktop it asks for the disk's recovery passphrase, which the owner types. Check with `findmnt -R /mnt`.

## 3. Install

The installer's Nix knows only `cache.nixos.org`; the cache of this repository is configured for the installed
system, not for the installer. Pass it on the command line, or the install compiles what only the cache has (Bambu
Studio takes about 40 minutes and its build directory would fill the installer's RAM):

```sh
. scripts/cache.env   # NIKS3_URL and CACHE_PUBLIC_KEY, the values the hosts use
sudo nixos-install --flake .#<host> --no-root-passwd \
  --option extra-substituters "$NIKS3_URL" --option extra-trusted-public-keys "$CACHE_PUBLIC_KEY"
sudo nixos-enter --root /mnt -c 'passwd todd'
```

`nixos-install --flake` turns on the `nix-command` and `flakes` features itself, so it needs no flag for them. The
user has no password until you set it here; secrets are not in the repository ([decisions](decisions.md#open)).

Before you reboot, check that the firmware will start the new system:

```sh
efibootmgr
```

The new system's entry must be first in `BootOrder`: `Limine` on a desktop, `Linux Boot Manager` on a server with systemd-boot. If it is not, put it first with
`sudo efibootmgr --bootorder <its number>,<the others>` (or choose it in the firmware's boot menu), or the
machine boots the installer from the network again. Then `reboot`.

## 4. After the first boot

1. Restore the data. The desktop: [Restore](backup-and-restore.md#restore); do the FFXIV data before the first
   launch of the launcher ([ffxiv](ffxiv.md)). The workstation: the restic restore at the end of
   [the workstation](backup-and-restore.md#the-workstation), after `/etc/restic/home.env` is written again (step 4 of
   [setting up a machine](../backup.md#setting-up-a-machine)). Join the WiFi again if it is wanted; its profile was
   not kept.
2. Secrets and tools, in a terminal after logging in (the login is yours; nothing here prints a value):

   ```fish
   home-secrets-sync
   mise install
   ```

   On a machine where Claude Code runs, also put the token of its service account into the keyring. The command asks for it; copy it from the
   vault Infrastructure:

   ```fish
   secret-tool store --label='1Password claude-code' service onepassword account claude-code
   ```

   `home-secrets-sync` writes the git, ssh, sops and mise files from 1Password, so the app has to be signed in, with Settings > Developer > "Integrate with 1Password CLI" on; `mise install` installs
   the tools that stay with mise (`rcp` and others, using the GitHub token the sync wrote). After that, compare the synced
   files with the old system's ([home](home.md)), as the status list says.
3. On a machine with the `faceUnlock` trait, enrol a face: `gaze add-face default`, then `gaze test`; `gaze doctor` checks the
   camera, the TPM and the PAM wiring. `gaze keyring --kwallet` stores the wallet's password, encrypted with the TPM, so a face at the
   login screen (Enter on the empty password field) opens KDE Wallet too; run it again after the wallet's password changes.
   `gazed` downloads its models to `/var/cache/gaze` at its first start, so it needs the internet then. If the infrared image stays dark, set `services.gaze.settings.cameras.emitter_enabled = true`. After a change of
   `security.level` in `nixos/modules/face-unlock.nix`, enrol again: faces belong to the model that recorded them.
   Install the sudo approval key (root-owned on purpose: a file the user can write would let any process of the user
   approve sudo). sudo is passwordless on the desktops, so it is only used if that is turned off
   ([decisions](decisions.md#open)):
   `op read op://Infrastructure/workstation-dotfiles/ssh_public_key | sudo install -D -m 644 -o root -g root /dev/stdin /etc/ssh/agent-auth-keys`.
4. Test what could not be tested before, and tick it in the [status list](README.md#status) with the result:
   sudo without a prompt (`sudo -k; sudo -n true`) and polkit with the face; time servers from the DHCP lease (`timedatectl timesync-status`); a Plasma
   Wayland session. The desktop also: the `it87` fan sensors in CoolerControl; OpenRGB after a suspend and resume;
   NVIDIA (`nvidia-smi`); FFXIV launches and logs in. The workstation also: VA-API on the Intel GPU (`vainfo`, from
   `nix shell nixpkgs#libva-utils`, lists the `iHD` driver).
5. Secure Boot: a machine is installed with it off (`boot.secureBoot.enable = false` in its host); turn it on as
   in [secure boot](secure-boot.md#turning-it-on). Then enrol the TPM for the disk ([disk encryption](disk-encryption.md#4-first-boot-and-the-tpm)); until
   then every boot asks for the passphrase.
6. The desktop: put anything the UI changed in CoolerControl back into `nixos/hosts/todds-desktop/coolercontrol/` (the daemon
   rewrites its own files).
