# Encrypting the desktops' system disks

How the root partition was encrypted in place with LUKS2, unlocked at boot by the TPM. Asked for by the owner on 2026-12-26.
Status: todds-desktop and todds-workstation **done on 2026-12-26**; both boot without a prompt. [andys-desktop](#andys-desktop) is not installed yet and
gets encrypted by its install. The workstation's own numbers and steps are in
[todds-workstation](#todds-workstation), and the numbered sections before it are the desktop's. Each box is ticked with the command
and result that verified it.

## What it gives

- The TPM releases the key only while the Secure Boot state (PCR 7) is the one it was enrolled in, so a removed drive, another
  operating system or Secure Boot switched off gets nothing. There is no prompt at a normal boot.
- It also protects what gaze seals with the TPM without any such condition: the KDE Wallet password and the faces
  (`nixos/modules/face-unlock.nix`).
- Not covered: a machine that is stolen whole and started gets as far as the login screen, and an attacker with the machine and time may
  get around an unlock without a PIN.
- `/boot` stays unencrypted (its images are signed). The Windows disk is not touched.
- The recovery passphrase opens the disk when the TPM does not: after a change of the firmware or of the Secure Boot keys.

| Secret | Issuer | Stored at | Used by |
| --- | --- | --- | --- |
| `Todds Desktop - Disk Recovery Key` (LUKS passphrase) | the owner, generated in 1Password | the owner's 1Password, item of that name; agents cannot read it | the owner, at the boot prompt and in the steps below |
| `Todds Workstation - Disk Recovery Key` (LUKS passphrase, not the desktop's) | the owner, generated in 1Password | the owner's 1Password, item of that name; agents cannot read it | the owner, at the workstation's boot prompt and in its steps |
| `Andys Desktop - Disk Recovery Key` (LUKS passphrase, his machine's own; **not made yet**) | the owner, generated in 1Password | the owner's 1Password, item of that name; agents cannot read it | the owner, at the install, the boot prompt and the TPM enrolment |

## Measured 2026-12-26, before the encryption

- System disk: the 2 TB Samsung 990 PRO, serial `S7KHNJ0L109592Y`. It was `nvme1n1` that day, and the Windows disk `nvme0n1`: use only
  the names under `/dev/disk/by-partlabel/`.
- Root: `disk-system-root`, 1,996,102,828,032 bytes, ext4 filling it exactly (487,329,792 blocks of 4096), 994G used. LUKS needs 32 MiB
  at the end, so the filesystem is shrunk first.
- Secure Boot on with the owner's keys and Microsoft's; TPM 2.0 usable (`systemd-analyze has-tpm2`: yes).
- The layout below evaluates (`system.build.toplevel.drvPath`), with `/` on `/dev/mapper/cryptroot`.
- Backup: the last run (2026-12-26 00:02) succeeded and holds 223 GB of the 938G in `/home`. Garage on the NAS has 1.9 TB free.

What that backup lacks:

| Left out | Size | Before the encryption |
| --- | --- | --- |
| `~/Windows` (marked `.do-not-backup`): `Games/FFXIV` 358G, `Temp/Backup` 164G, `Users/newic` 105G | 626G | not backed up: the originals are on the Windows disk (the owner, 2026-12-26) |
| Steam | 85G | downloads again |
| `Documents`, `Downloads` | 8.7G | in Nextcloud; check that it is in sync |
| caches, toolchains, mise's tools | about 9G | made again |
| `/var/lib`, `/etc`, `/root`: the Secure Boot keys, fingerprints, faces, network profiles | under 1G | step 1 |

## 1. Back up

Done on 2026-12-26. If the encryption starts on a later day, run the two backup commands again first and check Nextcloud again.

- [x] Nextcloud holds `Documents` and `Downloads`: compared with its sync databases, no file was missing or changed since the last sync, and
  there were no errors, conflicts or pending uploads.
- [x] A fresh backup of `/home` (snapshot `01c76a23`, 208.9 GiB), and one of the system's state into the same encrypted repository (`9b828bbb`):

  ```fish
  sudo systemctl start restic-backups-home
  sudo restic-home backup /var/lib /etc /root
  ```

- [x] All of it read back, not only the daily 1%: `sudo restic-home check --read-data` ended with `no errors were found` (2026-12-26 11:15).
- [x] A restore tried: `/var/lib/sbctl`, `/var/lib/fprint`, `/etc/ssh`, this repository's checkout and `~/.config/fish` restored to a scratch
  directory; `diff -r` found no difference.

## 2. Prepare the new system

- [x] The passphrase is in 1Password and opens on the owner's phone (the owner, 2026-12-26).
- [x] Pull request #237 marked ready (not merged), so that the owner only has to press merge in step 3.
- [x] The branch `todds-desktop-luks` (pull request #237; CI built it) has this in `nixos/hosts/todds-desktop/disko.nix`, in place of the
  root partition's `content`:

  ```nix
  content = {
    type = "luks";
    name = "cryptroot";
    settings = {
      allowDiscards = true;
      crypttabExtraOpts = [ "tpm2-device=auto" ];
    };
    content = {
      # the ext4 filesystem, as it is now
    };
  };
  ```

  It was merged only in step 3: comin would have deployed it, and an unencrypted disk does not boot with it.
- [x] The branch built and set as the next boot (generation 53) right before the reboot; comin kept running, since `main` did not change in
  between. From a checkout of the branch:

  ```fish
  sudo nixos-rebuild boot --flake .#todds-desktop
  ```

  To give up at this point, run `sudo nixos-rebuild boot --flake .#todds-desktop` from `main`.

## 3. Encrypt

Done by the owner on 2026-12-26, at the desktop with this page open on the phone; no agent took part. The machine is unusable until it is done:
about an hour and a half, estimated from a rehearsal at 400 MB/s. The same commands were rehearsed on 2026-12-26 on a 2 GB image, and every file in it
had the same SHA-256 afterwards. If a line does not show what is written here, stop there: nothing is lost by waiting.

1. In the firmware, switch Secure Boot off. Do not clear or reset its keys. Then boot from the network and choose the NixOS installer.
2. Become root and name the partition, so the later lines stay short:

   ```sh
   sudo -i
   P=/dev/disk/by-partlabel/disk-system-root
   lsblk -o NAME,SIZE,SERIAL,FSTYPE,MOUNTPOINTS $(readlink -f $P)
   lsblk -dno SERIAL /dev/$(lsblk -no PKNAME $P)
   ```

   Expect one line with `1.8T`, `ext4` and no mount point, then the serial `S7KHNJ0L109592Y`. **Stop if either differs.**
3. Check the filesystem, then shrink it by 32 MiB to make room for the encryption header:

   ```sh
   e2fsck -f $P
   resize2fs $P 487321600
   ```

   `e2fsck` runs five passes and ends with a line of file and block counts. `resize2fs` ends with `is now 487321600 (4k) blocks long`.
   Do not go on without that line.
4. Encrypt:

   ```sh
   cryptsetup reencrypt --encrypt --type luks2 --reduce-device-size 32m $P
   ```

   It warns that it `will overwrite data ... irrevocably`: it means the unencrypted form. Answer `YES` in capitals, then type the passphrase
   twice (nothing shows while typing). A progress line with the time left follows; it ends with `Finished`.

   Interrupted, even by a power cut: boot the installer again, repeat step 2 (it now shows `crypto_LUKS`), and run
   `cryptsetup reencrypt --resume-only $P`. Never start over, never format.
5. Open it with the passphrase, check it, and let the filesystem use the whole space again:

   ```sh
   cryptsetup open $P cryptroot
   e2fsck -f /dev/mapper/cryptroot
   resize2fs /dev/mapper/cryptroot
   mount -o ro /dev/mapper/cryptroot /mnt
   ls /mnt/home/todd
   umount /mnt
   cryptsetup close cryptroot
   ```

   `ls` shows the home folder.
6. Only now merge pull request #237 on the phone, before the reboot: comin starts at the next boot and must find the encrypted layout on `main`.
7. `reboot`, go into the firmware and switch Secure Boot back on. Then boot NixOS and type the passphrase at the prompt.

## 4. First boot and the TPM

From here an agent on the desktop can help again. Secure Boot must be on **before** the TPM is enrolled, because its state is what the key is
bound to.

- [x] Booted with the passphrase; `bootctl status` shows `Secure Boot: enabled (user)` and `lsblk` shows `/` on `cryptroot`.
- [x] TPM enrolled in key slot 1 (it asks for the passphrase, which shows that it still works in slot 0):

  ```fish
  sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-partlabel/disk-system-root
  ```

- [x] A reboot unlocks without a prompt (the owner; `systemd-cryptsetup@cryptroot` took a second). `cryptsetup open --token-only` cannot test this
  here: it does not find systemd's TPM plugin and fails with `No usable token`. `systemd-cryptsetup attach` with `tpm2-device=auto` does.
- [x] A copy of the LUKS header in the backup (snapshot `09be03e5`), since a damaged header loses the whole disk. After a change of a key
  slot make a new one, with the old file moved away first, since the command does not overwrite it:

  ```fish
  sudo cryptsetup luksHeaderBackup /dev/disk/by-partlabel/disk-system-root --header-backup-file /root/luks-header.img
  sudo restic-home backup /var/lib /etc /root
  ```

- [x] Face login and wallet unlock work (journal; `isOpen` on `kdewallet` is true), and `bootctl list` shows Windows; it was not started.
  Generations from before the encryption no longer boot; they leave the menu as new ones arrive.
- [x] [install](install.md) and [decisions](decisions.md) updated to the encrypted layout.

## If the TPM stops unlocking

Type the passphrase at the prompt. If Secure Boot is on as before, enrol again; this replaces the old enrolment:

```fish
sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-partlabel/disk-system-root
```

If nothing changed the firmware or the keys, find out why before enrolling: a changed Secure Boot state is what this guards against.

## todds-workstation

The same method as the desktop's, with this machine's numbers. It is on WiFi without a cable, so the installer boots from the owner's NixOS USB
stick, not from the network. An agent on the desktop ran the steps over SSH; the owner typed the passphrase.

### Measured 2026-12-26, before the encryption

- System disk: the 1 TB WD_BLACK SN770, serial `22472N801099`, the machine's only disk. No Windows.
- Root: `disk-system-root`, 995,908,124,672 bytes, ext4 filling it exactly (243,141,632 blocks of 4096), 83G used. Shrunk by 32 MiB it is
  243,133,440 blocks.
- Secure Boot on (`bootctl status`: `enabled (user)`), TPM 2.0 usable (`systemd-analyze has-tpm2`: yes).

### Prepare

- [x] Nextcloud holds `Documents` and `Downloads`: compared with its sync databases, none of the 328 files was missing or changed, and there were
  no errors, conflicts or pending transfers.
- [x] Backup of `/home` (snapshot `c799ece9`) and of `/var/lib`, `/etc` and `/root` (`72ccdea2`), 2026-12-26 13:52, right before
  the shutdown. `restic-home check --read-data` read all of it back without an error.
- [x] A restore tried: `/var/lib/sbctl`, `/etc/ssh`, this repository's checkout and `~/.config/fish`; `diff -r` found no difference.
- [x] The configuration is in pull request #241 (branch `todds-workstation-luks`), CI green. It was merged only in step 6.
- [x] The passphrase is in 1Password (the owner, 2026-12-26).
- [x] The branch set as the next boot (generation 34), right before the shutdown. Nothing else may be merged to `main` between this and step 6,
  because comin would deploy it over this:

  ```fish
  sudo nixos-rebuild boot --flake 'git+https://git.greyrock.io/greyrock-labs/nix-config?ref=todds-workstation-luks#todds-workstation'
  ```

  To give up at this point, run the same command with `ref=main`.

### Encrypt

Done on 2026-12-26. If a line does not show what is written here, stop there: nothing is lost by waiting.

1. The owner: in the firmware, switch Secure Boot off without clearing its keys, boot the USB stick, join the WiFi with `nmtui`, set a password
   and let the agent's key in ([install](install.md#an-agent-runs-the-install)).
2. The agent, as root in the installer: name the partition and check it.

   ```sh
   P=/dev/disk/by-partlabel/disk-system-root
   lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS $(readlink -f $P)
   lsblk -dno SERIAL /dev/$(lsblk -no PKNAME $P)
   ```

   Expect one line with `927.5G`, `ext4` and no mount point, then the serial `22472N801099`. **Stop if either differs.**
3. Check the filesystem, then shrink it by 32 MiB to make room for the encryption header:

   ```sh
   e2fsck -f -p $P
   resize2fs $P 243133440
   ```

   `resize2fs` ends with `is now 243133440 (4k) blocks long`. Do not go on without that line.
4. Encrypt inside `screen` (the installer has it, not `tmux`), so that a WiFi drop does not stop it:

   ```sh
   screen -S luks
   cryptsetup reencrypt --encrypt --type luks2 --reduce-device-size 32m $P
   ```

   The owner opens that session from the desktop with `ssh -t nixos@<address> sudo screen -x luks` and pastes the passphrase twice, so the agent
   never sees it. It took 36 minutes: 1.2 GiB/s at first, 435 MiB/s on average once the drive's write cache was full.

   Interrupted: boot the stick again and run `cryptsetup reencrypt --resume-only $P`. Never start over, never format.
5. `cryptsetup open $P cryptroot` in the same session (the owner pastes the passphrase), then `e2fsck -f -p /dev/mapper/cryptroot`,
   `resize2fs /dev/mapper/cryptroot` and a read-only mount of it, as in step 5 of the desktop's. The filesystem was clean and fills the device again (243,137,536 blocks).
6. Only now merge the configuration, before the reboot.
7. Reboot into the firmware (`systemctl reboot --firmware-setup`), pull the stick out, switch Secure Boot back on, boot and type the passphrase.

### First boot and the TPM

Secure Boot must be on **before** the TPM is enrolled, because its state is what the key is bound to.

- [x] Booted with the passphrase; `bootctl status` shows `Secure Boot: enabled (user)` and `/` is on `/dev/mapper/cryptroot`.
  `nix store verify --all --no-trust` found no damaged path, and no unit failed.
- [x] TPM enrolled in key slot 1 (the owner typed the passphrase), with the `systemd-cryptenroll` command of
  [section 4](#4-first-boot-and-the-tpm).
- [x] A reboot unlocks without a prompt (`systemd-cryptsetup@cryptroot` took 0.6 seconds); the login opened KDE Wallet (`isOpen` is true).
- [x] A copy of the LUKS header in the backup (snapshot `95a9c96e`), with the two commands of section 4; restored, it is identical.

## andys-desktop

Not done yet. It is a new install, so nothing is encrypted in place: `disko.nix` declares the LUKS2 layout and the install creates it.
The order matters, because the TPM key is bound to the Secure Boot state.

- [ ] The owner makes the passphrase in 1Password (the name is in the table above) and checks that it opens on the phone.
- [ ] Step 2 of the [install](install.md#2-partition-format-and-mount) asks for it; the owner types it. Afterwards `findmnt /mnt` shows
  `/dev/mapper/cryptroot`.
- [ ] The first boot asks for it, and so does every boot until the TPM is enrolled.
- [ ] Secure Boot turned on ([steps](secure-boot.md#turning-it-on)); `bootctl status` shows `Secure Boot: enabled (user)`.
- [ ] TPM enrolled, a reboot without a prompt, and a copy of the LUKS header in the backup, with the commands of
  [section 4](#4-first-boot-and-the-tpm). The backup needs `/etc/restic/home.env` first.
