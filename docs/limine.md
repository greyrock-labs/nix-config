# Limine

The owner's decision (2026-12-27): the desktops boot through [Limine](https://github.com/limine-bootloader/limine) with the Catppuccin theme.
A server has systemd-boot (owner, 2027-01-02), which can count failed starts and go back to the system before; Limine cannot. With
[Secure Boot](migration/secure-boot.md) lanzaboote signs it. dns-01 and dns-02 keep Limine until they are installed again or retired. The VPSs have GRUB.
`mySystem.boot.enable` gives a desktop Limine (`nixos/modules/limine.nix`) and a server systemd-boot (`nixos/modules/boot.nix`, `secure-boot.nix`);
`mySystem.boot.limine.enable` is for the two exceptions.

- The menu lists the newest 10 generations of the system profile and, as a group of its own, those of comin's profile. The first entry is the
  system installed last. Generations are the only snapshots: the system disks are ext4.
- The colours are Catppuccin Mocha with the mauve accent, read from the flake input `catppuccin-limine`; no wallpaper.
- Windows (todds-desktop): `mySystem.boot.limine.windowsEsp` is the partition UUID of Windows' own ESP, and Limine starts it from there.
- [Secure Boot](migration/secure-boot.md) uses the same keys as before. The TPM unlock of an [encrypted disk](migration/disk-encryption.md) is bound to
  PCR 7, and Limine measures only into PCRs 8 and 9. On todds-desktop the TPM's event log has the owner's certificate in PCR 7 once, although
  it verified both systemd-boot and the kernel image, so Limine signed with it gives the same value: the disk unlocked without enrolling again.
- `nixos/tests/limine.nix` boots it in a VM and takes a picture of the menu, with Secure Boot on, as a desktop and as a server. CI runs it when something in it changed ([CI](ci.md)).

## When it does not start

A bad update: choose an older generation in Limine's menu.

Only the firmware's `Limine` entry starts the machine: there is no `EFI/BOOT/BOOTX64.EFI` for a firmware that lost its entries.
Then boot a NixOS installer, find the NixOS ESP's disk and partition number (`lsblk -o NAME,SIZE,PARTTYPENAME,PARTN`; Windows has an ESP too) and add the
entry again:
`efibootmgr -c -d <disk> -p <partition> -L Limine -l '\efi\limine\BOOTX64.EFI'`.

## Status

- [x] todds-desktop (2026-12-27): `bootctl status` shows `Secure Boot: enabled (user)` and Limine as the current boot loader, `efibootmgr` has
  `BootCurrent` and the first of `BootOrder` on Limine, and the owner saw no passphrase prompt. The Windows entry starts Windows, which
  shows Secure Boot on (owner).
- [x] todds-desktop (2026-12-27): the old systemd-boot, its images and the copy of Windows' boot files are off the ESP (`EFI/systemd`, `EFI/BOOT`,
  `EFI/Linux`, `EFI/nixos`, `EFI/Microsoft`, `loader`), and the three firmware entries for them are deleted. `find /boot -type f` lists only
  Limine, its configuration, the kernel and the initrd; their checksums match and `sbctl verify` shows Limine signed.
- [x] todds-workstation (2026-12-27): `bootctl status` shows `Secure Boot: enabled (user)` and Limine as the current boot loader, `efibootmgr` has
  `BootCurrent` and the first of `BootOrder` on Limine, and the journal has the disk unlocked 0.6 seconds after the attempt began, by the TPM.
- [x] todds-workstation (2026-12-27): the old systemd-boot, its images and its two firmware entries are gone, as on todds-desktop, with the same
  checks and results.
- [ ] andys-desktop: configured, so the install puts Limine on it; not installed yet. Its Windows entry needs `windowsEsp`, read at the install.
- [x] Limine on every desktop without a setting in its host, and lanzaboote out of the flake (2026-12-27): all 11 systems evaluated to the same
  store path before and after.
- [x] dns-02 (2026-12-30): `bootctl status` shows `Secure Boot: enabled (user)` and Limine as the current boot loader, and the disk unlocks by the TPM.
- [x] dns-02 (2026-12-31): the old systemd-boot is off the ESP (`EFI/systemd`, `EFI/BOOT`, `EFI/nixos`, `EFI/Linux`, `loader`) and its firmware
  entry `Linux Boot Manager` is deleted: `ls /boot /boot/EFI` shows only `limine` beside `EFI`, and `sbctl verify` has Limine signed. `efibootmgr`
  still lists the firmware's own `UEFI OS` entry, second after Limine; its file is gone.
- [ ] dns-01: configured, with [its encryption](migration/disk-encryption.md#dns-01).
