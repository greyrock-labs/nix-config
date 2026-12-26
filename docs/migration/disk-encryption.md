# Encrypting todds-desktop's system disk

The plan for encrypting the root partition in place with LUKS2, unlocked at boot by the TPM. Asked for by the owner on 2026-12-26.
Status: **not started**; nothing on the disk has changed. Each box below is ticked with the command and result that verified it.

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
| `todds-desktop disk recovery` (LUKS passphrase) | the owner, generated in 1Password | the owner's 1Password, item of that name; agents cannot read it | the owner, at the boot prompt and in the steps below |

## Measured 2026-12-26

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
| `~/Windows` (marked `.do-not-backup`): `Games/FFXIV` 358G, `Temp/Backup` 164G, `Users/newic` 105G | 626G | in the backup until step 5 |
| Steam | 85G | downloads again |
| `Documents`, `Downloads` | 8.7G | in Nextcloud; check that it is in sync |
| caches, toolchains, mise's tools | about 9G | made again |
| `/var/lib`, `/etc`, `/root`: the Secure Boot keys, fingerprints, faces, network profiles | under 1G | step 1 |

## 1. Back up

- [ ] `~/Windows` is in the backup, only until the encryption is done (the owner, 2026-12-26). Its `.do-not-backup` was deleted that day and stays
  away until [step 5](#5-take-windows-out-of-the-backup-again): with it back, new snapshots lack the folder and the retention would in time drop
  the ones that have it.
- [ ] Nextcloud shows no pending files.
- [ ] A fresh backup of `/home`, and one of the system's state into the same encrypted repository:

  ```fish
  sudo systemctl start restic-backups-home
  sudo restic-home backup /var/lib /etc /root
  ```

- [ ] All of it read back, not only the daily 1%: `sudo restic-home check --read-data` ends with `no errors were found`.
- [ ] A restore tried: one folder restored to a scratch directory and compared with `diff -r`.

## 2. Prepare the new system

- [ ] The passphrase exists in 1Password and can be read on another device.
- [ ] A branch with this in `nixos/hosts/todds-desktop/disko.nix`, in place of the root partition's `content`:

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

  Open its pull request and let CI pass, but **do not merge it yet**: comin would deploy it, and an unencrypted disk does not boot with it.
- [ ] comin stopped, so it adds no generation on top, then the branch built as the next boot, from a checkout of it:

  ```fish
  sudo systemctl stop comin
  sudo nixos-rebuild boot --flake .#todds-desktop
  ```

  To give up at this point, start comin and run `sudo nixos-rebuild boot --flake .#todds-desktop` from `main`.

## 3. Encrypt

The disk must not be in use, so this runs in the netboot installer ([install](install.md#an-agent-runs-the-install) has the login). It is
not signed, so switch Secure Boot off in the firmware first; do not clear its keys. The machine is unusable until it is done;
`cryptsetup` shows the time left.

- [ ] The right disk: `lsblk -o NAME,SIZE,SERIAL,FSTYPE,PARTLABEL` shows `disk-system-root` on serial `S7KHNJ0L109592Y`, `ext4`, not mounted.
- [ ] Shrunk by 32 MiB, without errors:

  ```sh
  P=/dev/disk/by-partlabel/disk-system-root
  sudo e2fsck -f $P
  sudo resize2fs $P 487321600
  ```

- [ ] Encrypted. The owner types the passphrase. If it is interrupted, even by a power cut, run
  `sudo cryptsetup reencrypt --resume-only $P`: never start over and never format.

  ```sh
  sudo cryptsetup reencrypt --encrypt --type luks2 --reduce-device-size 32m $P
  ```

- [ ] Opened with the passphrase, checked, grown to fill the space again, and readable:

  ```sh
  sudo cryptsetup open $P cryptroot
  sudo e2fsck -f /dev/mapper/cryptroot
  sudo resize2fs /dev/mapper/cryptroot
  sudo mount -o ro /dev/mapper/cryptroot /mnt && ls /mnt/home/todd
  sudo umount /mnt && sudo cryptsetup close cryptroot
  ```

- [ ] The pull request merged now, while the machine is down: comin starts at the next boot and must find the encrypted layout on `main`.

## 4. First boot and the TPM

- [ ] Secure Boot back on in the firmware **before** the TPM is enrolled, because its state is what the key is bound to.
- [ ] Booted with the passphrase; `bootctl status` shows `Secure Boot: enabled (user)` and `lsblk` shows `/` on `cryptroot`.
- [ ] TPM enrolled (it asks for the passphrase):

  ```fish
  sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-partlabel/disk-system-root
  ```

- [ ] A reboot unlocks without a prompt.
- [ ] The passphrase still works: `sudo cryptsetup open --test-passphrase /dev/disk/by-partlabel/disk-system-root`.
- [ ] A copy of the LUKS header in the backup, since a damaged header loses the whole disk:

  ```fish
  sudo cryptsetup luksHeaderBackup /dev/disk/by-partlabel/disk-system-root --header-backup-file /root/luks-header.img
  sudo restic-home backup /root
  ```

- [ ] Face login, wallet unlock and Windows in the boot menu still work. Generations from before the encryption no longer boot; they leave the
  menu as new ones arrive.
- [ ] [install](install.md), [decisions](decisions.md) and the disk table updated to the encrypted layout.

## 5. Take `~/Windows` out of the backup again

Required by the owner (2026-12-26), once every box of step 4 is ticked. The marker alone stops only new copies; the second command removes the
folder from the snapshots that have it, and the third frees the space on the NAS.

- [ ] Marked and removed, while `restic-backups-home` is not running:

  ```fish
  touch ~/Windows/.do-not-backup
  sudo restic-home rewrite --forget --exclude /home/todd/Windows --path /home
  sudo restic-home prune
  ```

- [ ] Gone: `sudo restic-home find --path /home '/home/todd/Windows/*'` finds nothing, and `sudo restic-home stats --mode raw-data` is
  back near its size before.
- [ ] The next daily run succeeds and `~/Windows` holds the marker.

## If the TPM stops unlocking

Type the passphrase at the prompt. If Secure Boot is on as before, enrol again; this replaces the old enrolment:

```fish
sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7 /dev/disk/by-partlabel/disk-system-root
```

If nothing changed the firmware or the keys, find out why before enrolling: a changed Secure Boot state is what this guards against.
