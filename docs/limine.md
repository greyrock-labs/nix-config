# Limine

The owner's decision (2026-12-27): every machine boots through [Limine](https://github.com/limine-bootloader/limine) with the Catppuccin theme.
Machines move one at a time with `mySystem.boot.loader = "limine"` in their host (`nixos/modules/limine.nix`); the others keep
`systemd-boot` (the option's default) or, on the VPSs, GRUB.

- The menu lists the newest 10 generations of the system profile and, as a group of its own, those of comin's profile. The first entry is the
  system installed last. Generations are the only snapshots: the system disks are ext4.
- The colours are Catppuccin Mocha with the mauve accent, read from the flake input `catppuccin-limine`; no wallpaper.
- Windows (todds-desktop): `mySystem.boot.limine.windowsEsp` is the partition UUID of Windows' own ESP, and Limine starts it from there.
- [Secure Boot](migration/secure-boot.md) uses the same keys as before. The TPM unlock of an [encrypted disk](migration/disk-encryption.md) is bound to
  PCR 7, and Limine measures only into PCRs 8 and 9. On todds-desktop the TPM's event log has the owner's certificate in PCR 7 once, although
  it verified both systemd-boot and the kernel image, so Limine signed with it should give the same value.
- `nixos/tests/limine.nix` boots it in a VM and takes a picture of the menu, once with Secure Boot on the desktops' nixpkgs and once without on the
  servers'. Both passed on 2026-12-27.

## Moving a machine

1. Set `boot.loader = "limine"` in the host and merge. The switch installs Limine beside the old boot loader and puts it first in the firmware's boot
   order; it does not touch systemd-boot and its entries.
2. Check on the machine: `efibootmgr` has `Limine` first in `BootOrder`, and with Secure Boot `sudo sbctl verify` shows `BOOTX64.EFI` in
   `EFI/limine` signed.
3. Reboot with someone at the screen or a remote console, and on an encrypted desktop with the recovery passphrase at hand. On a server do it
   right away: `mySystem.autoReboot` otherwise does it at night.
4. If it does not start, choose `Linux Boot Manager` in the firmware's boot menu: that is the old systemd-boot with the generations from before.
5. After a boot through Limine, `bootctl status` names it as the current boot loader. Remove the old loader from the ESP and its firmware entry only
   after that.

## Status

- [ ] todds-desktop: configured; not booted through Limine yet. The old systemd-boot and the copy of Windows' boot files are still on its ESP.
- [ ] todds-workstation: when the owner is at it.
- [ ] andys-desktop: not installed yet.
- [ ] tailscale-exit-01, dns-02, dns-01, nas: after the desktop has booted.
- [ ] resolver-01, resolver-02, public-edge, fluxer: they boot from BIOS and have no FAT partition, which Limine needs (it does not read ext4; the NixOS
  module refuses). Each needs part of its swap partition turned into a FAT `/boot` first.
- [ ] Then: Limine as the default of `mySystem.boot.loader`, and lanzaboote and systemd-boot out of the flake.
