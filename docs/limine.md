# Limine

The owner's decision (2026-12-27): the desktops boot through [Limine](https://github.com/limine-bootloader/limine) with the Catppuccin theme.
The servers keep systemd-boot, the VPSs GRUB.
Machines move one at a time with `mySystem.boot.loader = "limine"` in their host (`nixos/modules/limine.nix`); the others keep
`systemd-boot` (the option's default) until then.

- The menu lists the newest 10 generations of the system profile and, as a group of its own, those of comin's profile. The first entry is the
  system installed last. Generations are the only snapshots: the system disks are ext4.
- The colours are Catppuccin Mocha with the mauve accent, read from the flake input `catppuccin-limine`; no wallpaper.
- Windows (todds-desktop): `mySystem.boot.limine.windowsEsp` is the partition UUID of Windows' own ESP, and Limine starts it from there.
- [Secure Boot](migration/secure-boot.md) uses the same keys as before. The TPM unlock of an [encrypted disk](migration/disk-encryption.md) is bound to
  PCR 7, and Limine measures only into PCRs 8 and 9. On todds-desktop the TPM's event log has the owner's certificate in PCR 7 once, although
  it verified both systemd-boot and the kernel image, so Limine signed with it gives the same value: the disk unlocked without enrolling again.
- `nixos/tests/limine.nix` boots it in a VM and takes a picture of the menu, with Secure Boot on. It passed on 2026-12-27.

## Moving a machine

1. Set `boot.loader = "limine"` in the host and merge. The switch installs Limine beside the old boot loader and puts it first in the firmware's boot
   order; it does not touch systemd-boot and its entries.
2. Check on the machine: `efibootmgr` has `Limine` first in `BootOrder`, and with Secure Boot `sudo sbctl verify` shows `BOOTX64.EFI` in
   `EFI/limine` signed.
3. Reboot with someone at the screen or a remote console, and on an encrypted desktop with the recovery passphrase at hand.
4. If it does not start and the old loader is still there, choose `Linux Boot Manager` in the firmware's boot menu: that is the old systemd-boot with the generations from before.
5. After a boot through Limine, `bootctl status` names it as the current boot loader. Remove the old loader from the ESP and its firmware entry only
   after that.

Without the old loader only the firmware's `Limine` entry starts the machine: there is no `EFI/BOOT/BOOTX64.EFI` for a firmware that lost its entries.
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
- [ ] Then: Limine as the default of `mySystem.boot.loader` on desktops, and lanzaboote out of the flake.
