# Secure Boot

Secure Boot is on where `mySystem.boot.secureBoot.enable` is (`nixos/modules/secure-boot.nix`): todds-desktop and todds-workstation, and andys-desktop
once it is installed. What is signed, with the owner's keys in `/var/lib/sbctl`, depends on the boot loader (`mySystem.boot.loader`):

- `systemd-boot`: lanzaboote installs systemd-boot and signs it and every generation's unified kernel image.
- `limine` ([Limine](../limine.md)): only `EFI/limine/BOOTX64.EFI` is signed. It carries the checksum of `limine.conf`, which has the checksums of
  the kernels and initrds, and refuses to boot when one does not match. `sbctl verify` therefore lists the kernels as not signed.

The keys are made on the machine and never leave it; they are not in this repository or in OpenBao. Microsoft's keys
are enrolled beside them, so Windows and option ROMs (the desktop's graphics card, network boot) still start. Each machine
has its own keys. A machine is installed with the option off and turned on afterwards with the steps below.

Done on the desktop (2026-12-20): keys created, `sbctl verify` showed systemd-boot, `BOOTX64.EFI` and every
generation's image signed (only the `kernel-*` file unsigned, as expected), `sbctl status` showed setup mode before
`sbctl enroll-keys --microsoft`, and after switching it on `bootctl status` shows `Secure Boot: enabled (user)`.
The Windows entry below is in place (`auto-windows` in systemd-boot's menu, checked 2026-12-21).

Done on the workstation (2026-12-21; it has no Windows, so the Windows section does not apply): keys created,
`sbctl verify` after the rebuild showed `BOOTX64.EFI`, systemd-boot and the three generations' images signed (only the
`kernel-*` file unsigned), `sbctl status` showed setup mode after the firmware's keys were cleared,
`sbctl enroll-keys --microsoft` ran, and with Secure Boot switched on `bootctl status` shows `Secure Boot: enabled
(user)`. Microsoft's keys are enrolled there too, for the option ROMs of network boot and Thunderbolt devices.

## Turning it on

The owner runs these on the machine, in order (`<host>` is the machine's name). Each step is safe to stop after: until Secure Boot is switched on in
the firmware (step 5), the machine boots as before.

1. Create the keys, once, before the first rebuild with Secure Boot on (the rebuild fails without them and leaves the
   running system as it was; comin's automatic deploy fails the same way until they exist):

   ```fish
   sudo nix --extra-experimental-features 'nix-command flakes' run nixpkgs#sbctl -- create-keys
   ```

2. Rebuild, then check that the boot loader is signed (with systemd-boot, everything except the `kernel-*` files):

   ```fish
   cd ~/src/greyrock-labs/nix-config; and git pull; and sudo nixos-rebuild switch --flake .#<host>
   sudo sbctl verify
   ```

3. Reboot into the firmware setup and put Secure Boot into setup mode: the firmware still holds the keys CachyOS
   enrolled, whose private halves were not kept. On the desktop's board it is under Boot → Secure Boot (mode Custom,
   then the key management entry that resets to setup mode or deletes all Secure Boot variables). On the workstation
   (Intel NUC 12, F2 at power-on) it is in the Secure Boot settings under Boot; the entry that clears the Secure Boot
   data or keys is the one (menu names not recorded yet). Leave Secure Boot off, save and boot NixOS; `sudo sbctl
   status` then shows `Setup Mode: Enabled`.

4. Enroll the keys, with Microsoft's:

   ```fish
   sudo sbctl enroll-keys --microsoft
   ```

5. Reboot into the firmware setup, switch Secure Boot on, save and boot. Then `bootctl status` shows
   `Secure Boot: enabled (user)`.

## Windows in the boot menu

With Limine, set `mySystem.boot.limine.windowsEsp`; nothing is copied. The rest of this section is for systemd-boot.

Windows is on the second disk with its own ESP, which systemd-boot does not scan; it lists Windows by itself when the
Windows boot manager is on its own ESP. Copying Windows' boot files there adds the entry; they are signed by
Microsoft, so they boot with Secure Boot on. The copy does not follow Windows updates to its own ESP; repeat it if
the Windows entry stops working.

```fish
sudo mkdir -p /mnt/win-esp
sudo mount -o ro /dev/disk/by-partuuid/62bed647-8ec0-4cf1-afa5-5283f4406fa7 /mnt/win-esp
sudo cp -r /mnt/win-esp/EFI/Microsoft /boot/EFI/
sudo umount /mnt/win-esp
```
