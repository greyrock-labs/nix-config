# Encrypting the system disks

How the root partition was encrypted in place with LUKS2, unlocked at boot by the TPM. Asked for by the owner on 2026-12-26.
Status: todds-desktop and todds-workstation **done on 2026-12-26**; both boot without a prompt. [andys-desktop](#andys-desktop) is not installed yet and
gets encrypted by its install. [dns-02](#dns-02) is the first server, **done on 2026-12-30**; [dns-01](#dns-01) is next. The workstation's own numbers and steps are in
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
| `dns-02 - Disk Recovery Key` (LUKS passphrase, that machine's own) | the owner, six `diceware` words | the owner's 1Password, item of that name; agents cannot read it | the owner, at dns-02's boot prompt (JetKVM) and in its steps |
| `dns-01 - Disk Recovery Key` (LUKS passphrase, that machine's own) | the owner, six `diceware` words | the owner's 1Password, item of that name; agents cannot read it | the owner, at dns-01's boot prompt (screen and keyboard) and in its steps |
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
  sudo nixos-rebuild boot --flake 'git+https://github.com/greyrock-labs/nix-config?ref=todds-workstation-luks#todds-workstation'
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

## dns-02

Done on 2026-12-30. The desktop's method with this machine's numbers, from an installer that nixos-anywhere starts from the running system, so
no stick or network boot. dns-01 served DNS and DHCP alone from step 5 to the first boot, about an hour and a half: do not touch dns-01, or change an IP address in
NetBox, meanwhile. Without Secure Boot the TPM key would be bound to nothing useful, so [Secure Boot](secure-boot.md#dns-02) is prepared first
(keys enrolled) and switched on in step 12.

### Measured 2026-12-30, before the encryption

- System disk: the 800 GB Intel SSD, serial `PHWL52240391800RGN`, the machine's only disk.
- Root: `disk-system-root`, 799,090,409,472 bytes, ext4 filling it exactly (195,090,432 blocks of 4096), 5.7G used. Shrunk by 32 MiB it is
  195,082,240 blocks.
- TPM 2.0 usable (`systemd-analyze has-tpm2`: yes).
- What is worth keeping: Technitium's and Kea's state in `/var/lib/private`, the AppRole in `/var/lib/openbao-agent`, Caddy's account in
  `/var/lib/caddy`, the Secure Boot keys in `/var/lib/sbctl` and the SSH host keys. No copy of the LUKS header is kept: with that state the
  host can be installed again, and dns-01 has the same zones and leases.

### Encrypt

Run from todds-desktop, one block at a time. If a line does not show what is written here, stop there: nothing is lost by waiting.

- [x] 1. The passphrase is in 1Password, under the name in the table above (the owner, 2026-12-30).
- [x] 2. The way back in works, in case the power fails while the disk is being encrypted: with Secure Boot off, dns-02 started a NixOS installer
  from the network through the JetKVM, then its disk again (the owner, 2026-12-30). Do step 3's checks before and after.
- [x] 3. (2026-12-30, after the last reboot.) dns-01 carries DNS and DHCP. It answers both names, and `state` is `hot-standby` on both hosts (from a checkout of this repository):

  ```fish
  dig +short @10.1.20.23 cloudflare.com; dig +short @10.1.20.23 dns-02.internal.greyrock.io
  for h in dns-01 dns-02; ssh $h.internal.greyrock.io sudo nix shell nixpkgs#python3 -c python3 - ha-heartbeat < scripts/kea-command.py; end
  ```

- [x] 4. The encrypted layout is the next boot. `boot` ends without an error, and the second line shows `cryptroot` in the
  system that Limine starts by default, and Limine signed:

  ```fish
  ssh dns-02.internal.greyrock.io "sudo systemctl stop comin auto-reboot.timer; and sudo nixos-rebuild boot --refresh --flake github:greyrock-labs/nix-config/dns-02-luks#dns-02"; and echo staged
  ssh dns-02.internal.greyrock.io 'grep cryptroot (sudo grep -m1 -o "/nix/store/[^ ]*-nixos-system[^ /]*" /boot/limine/limine.conf)/etc/fstab; and sudo sbctl verify /boot/EFI/limine/BOOTX64.EFI'
  ```

- [x] 5. The state, stopped, in one file on the desktop, whose disk is encrypted (`~/.cache` is not in the backup). The last command compares
  the file with dns-02's disk and must print `state matches`:

  ```fish
  set T ~/.cache/dns-02-state.tar
  install -m 600 /dev/null $T
  set S var/lib/private var/lib/kea var/lib/openbao-agent var/lib/caddy var/lib/sbctl etc/ssh
  ssh dns-02.internal.greyrock.io 'sudo systemctl stop kea-sync kea-dhcp4-server technitium-dns-server caddy'; and ssh dns-02.internal.greyrock.io sudo tar -C / -cf - $S > $T; and ssh dns-02.internal.greyrock.io sudo tar -C / -df - < $T; and echo state matches
  ```

  **To give up** here or at step 4, put the plain layout back and start everything again; then repeat step 3's checks:

  ```fish
  ssh dns-02.internal.greyrock.io "sudo nixos-rebuild boot --refresh --flake github:greyrock-labs/nix-config/main#dns-02; and sudo systemctl start technitium-dns-server kea-dhcp4-server kea-sync caddy comin auto-reboot.timer"
  ```

  From the installer, as long as step 9 has not started: `reboot`, choose a generation from before step 4 in Limine's menu through the
  JetKVM (each one step 4 made, also in a failed attempt, expects an encrypted disk), then the command above. dns-02 has no `git`, hence `github:`.

- [x] 6. The installer runs, from memory. **Only the phase `kexec`**: `disko` would wipe the disk.

  ```fish
  nix run nixpkgs#nixos-anywhere -- --flake 'git+https://github.com/greyrock-labs/nix-config?ref=dns-02-luks#dns-02' --target-host todd@dns-02.internal.greyrock.io --phases kexec
  ssh -t root@dns-02.internal.greyrock.io
  ```

  The installer has no `cryptsetup` and no `tmux`. Both come from nixpkgs into its memory, the first line before the second, and every later
  step runs in that session. After a lost connection the first line with `attach -t luks` in place of `new -s luks` opens it again.

  ```sh
  nix --extra-experimental-features 'nix-command flakes' run nixpkgs#tmux -- new -s luks
  nix --extra-experimental-features 'nix-command flakes' shell nixpkgs#cryptsetup
  ```

- [x] 7. In that session, look at the partition:

  ```sh
  P=/dev/disk/by-partlabel/disk-system-root
  lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS $(readlink -f $P); lsblk -dno SERIAL /dev/$(lsblk -no PKNAME $P)
  ```

  Expect `744.2G`, `ext4`, no mount point and the serial `PHWL52240391800RGN`. **Stop if any of them differs.**
- [x] 8. Shrink the filesystem:

  ```sh
  e2fsck -f -p $P && resize2fs $P 195082240
  ```

  It ends with `is now 195082240 (4k) blocks long`. Do not go on without that line. When `e2fsck` corrected something it stops before the shrink:
  run the block again.
- [x] 9. Encrypt. Answer `YES`, then type the passphrase twice:

  ```sh
  cryptsetup reencrypt --encrypt --type luks2 --reduce-device-size 32m $P
  ```

  It took 81 minutes (156.8 MiB/s). Interrupted: connect again, or after a power cut start the installer of step 2. Set `P` again and look at the partition as in step 7 (it now
  shows `crypto_LUKS`), then run `cryptsetup reencrypt --resume-only $P`. Never start over, never format.
- [x] 10. Open it, check it, let the filesystem use the whole space again, and look inside. Go on only when it prints `ready`. When `e2fsck` repaired
  something it stops here: run `e2fsck -f -p` until it finds nothing, then the rest:

  ```sh
  cryptsetup open $P cryptroot && e2fsck -f -p /dev/mapper/cryptroot && resize2fs /dev/mapper/cryptroot &&
    mount -o ro /dev/mapper/cryptroot /mnt && ls /mnt/var/lib && umount /mnt && cryptsetup close cryptroot && echo ready
  ```

- [x] 11. Only now merge the pull request with the layout, before the reboot: comin must find it on `main`.
- [x] 12. `reboot`, go into the firmware through the JetKVM, switch Secure Boot on, boot and type the passphrase.
  If it does not start, switch Secure Boot off and try again; if that fails too, open the disk from the installer of step 2.

### First boot and the TPM

- [x] `bootctl status` shows `Secure Boot: enabled (user)`, `/` is on `/dev/mapper/cryptroot`, no unit failed, and step 3's checks pass, also with
  `@10.1.20.25`.
- [x] TPM enrolled in key slot 1, with the `systemd-cryptenroll` command of [section 4](#4-first-boot-and-the-tpm).
- [x] A reboot unlocks without a prompt (the owner; `systemd-cryptsetup@cryptroot` took 0.6 seconds).
- [x] The copy of the state is deleted (`rm ~/.cache/dns-02-state.tar`): it holds the AppRole, the Secure Boot keys and the SSH host keys.
- [x] What nixos-anywhere left on the host is deleted: `~/kexec`, and `~/.ssh/authorized_keys` with only its temporary key.

## dns-01

Not done yet. The steps are [dns-02](#dns-02)'s, with `dns-01` for `dns-02` in every command, the branch `dns-01-secure-boot-luks`, dns-02
(`10.1.20.25`) as the peer that step 3 checks, and these differences. The disk is the same model and size, so the numbers in steps 7 and 8 hold,
but **the serial is `PHWL4343005F800RGN`**. One pull request has both Secure Boot and the layout, so the Secure Boot keys come first.

- **OpenBao.** The NAS's OpenBao unseals through dns-01. While dns-01 is down, do not restart the NAS or its OpenBao: it would stay sealed.
- **The TPM is never cleared** in the firmware: the unlocker's keys in `/var/lib/openbao-unseal` are encrypted to it.
- **The way back in** (step 2) is an installer on a USB stick, with a screen and a keyboard on the machine: its JetKVM went to the Home Assistant
  machine on 2027-01-02. Network boot is served by dns-01 itself. Where dns-02's steps use the JetKVM, use these.
- **Step 4**: dns-01 has no `sbctl` before it runs the new system, so the second line takes the staged system's own:

  ```fish
  command ssh dns-01.internal.greyrock.io 'set s (sudo grep -m1 -o "/nix/store/[^ ]*-nixos-system[^ /]*" /boot/limine/limine.conf); and grep cryptroot $s/etc/fstab; and sudo $s/sw/bin/sbctl verify /boot/EFI/limine/BOOTX64.EFI'
  ```

- **Step 5** also stops `openbao` and `dns-sync`, and `S` also has `var/lib/openbao-unseal`. To give up, start those two as well.
- **DHCP** moves to dns-02 at once, instead of after a minute without an answer, when dns-02's Kea gets `ha-maintenance-start` before dns-01 stops
  (`scripts/kea-command.py`, as in step 3; seen 2026-12-31). It lasts for one stop: when dns-01 is back, both return to `hot-standby` by themselves.
  Giving up before dns-01's Kea was stopped: send dns-02 `ha-maintenance-cancel`, then check `state` as in step 3.
- **`command ssh`, not `ssh`,** in Ghostty. Without its terminfo on the host, Ghostty 1.4.0's `ssh` wrapper runs the remote command twice, the first
  time with `command -v tic` behind it (dns-01's journal, 2026-12-31).

Before the encryption:

- [x] Measured (2026-12-30): root is 799,090,409,472 bytes, ext4 of 195,090,432 blocks, 6.6G used; 909 MiB free on the ESP; TPM 2.0 usable; the disk
  has no reallocated or pending sector; kexec is allowed.
- [x] (2026-12-31) The Secure Boot keys are made (`/var/lib/sbctl/keys` has `db`, `KEK` and `PK`) and the passphrase is in 1Password: read back, it
  has 6 words.
- [x] (2026-12-31) The vendor's keys are cleared in the firmware, with Secure Boot off, and `sbctl enroll-keys --microsoft` ran from the disk: the
  firmware's `PK`, `KEK` and `db` contain the certificates of `/var/lib/sbctl/keys`. After one more reboot `bootctl status` shows
  `Secure Boot: disabled` without `(setup)`.
- [ ] The installer starts from the USB stick, and after that the machine starts from its own disk again.

Then steps 3 to 12 and the first boot, as on dns-02. In addition, after the first boot:

- [ ] `openbao` runs on dns-01 and is unsealed, and `https://bao.greyrock.io/v1/sys/health` answers 200.
- [ ] The NAS reaches the unlocker, which that 200 does not show. After `sudo systemctl start openbao-backup` on the NAS, its journal says
  `unlocker certificate valid until`. Only then may the NAS restart.
- [ ] The old systemd-boot is off the ESP, as in [Limine](../limine.md).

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
