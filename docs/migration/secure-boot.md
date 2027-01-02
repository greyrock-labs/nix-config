# Secure Boot

Secure Boot is on where `mySystem.boot.secureBoot.enable` is (`nixos/modules/secure-boot.nix`): todds-desktop, todds-workstation and dns-02, dns-01 once its
[steps](disk-encryption.md#dns-01) are done, and andys-desktop once it is installed. These have [Limine](../limine.md); a new server has
[systemd-boot](#a-server-with-systemd-boot). Of [Limine](../limine.md) only `EFI/limine/BOOTX64.EFI` is signed, with the owner's keys in `/var/lib/sbctl`. It carries the
checksum of `limine.conf`, which has the checksums of the kernels and initrds, and refuses to boot when one does not match. `sbctl verify`
therefore lists the kernels as not signed. A deployment that cannot sign it fails before it changes the boot files.

The keys are made on the machine and never leave it; they are not in this repository or in OpenBao. Microsoft's keys
are enrolled beside them, so Windows and option ROMs (the desktop's graphics card, network boot) still start. Each machine
has its own keys. A machine is installed with the option off, except by the router's installer, and turned on afterwards with the steps below.

Both desktops turned it on with lanzaboote and systemd-boot, which Limine replaced on 2026-12-27 with the same keys.

Done on the desktop (2026-12-20): keys created, `sbctl verify` showed systemd-boot, `BOOTX64.EFI` and every
generation's image signed (only the `kernel-*` file unsigned, as expected), `sbctl status` showed setup mode before
`sbctl enroll-keys --microsoft`, and after switching it on `bootctl status` shows `Secure Boot: enabled (user)`.

Done on the workstation (2026-12-21; it has no Windows, so the Windows section does not apply): keys created,
`sbctl verify` after the rebuild showed `BOOTX64.EFI`, systemd-boot and the three generations' images signed (only the
`kernel-*` file unsigned), `sbctl status` showed setup mode after the firmware's keys were cleared,
`sbctl enroll-keys --microsoft` ran, and with Secure Boot switched on `bootctl status` shows `Secure Boot: enabled
(user)`. Microsoft's keys are enrolled there too, for the option ROMs of network boot and Thunderbolt devices.

## A server with systemd-boot

lanzaboote puts each generation into one signed image, `EFI/Linux/nixos-generation-<n>-….efi`, and signs systemd-boot. `sbctl verify` lists them all as
signed, and only the kernels and initrds beside them as not signed: the images have their checksums. The keys and the steps below are the same, with
two differences:

- The router has the option on from the start, and its [installer](../servers/README.md#the-router) makes the keys and installs the signed files. Skip step 1 and the rebuild in step 2, look at the files, and go on with step 3.
- In step 2 the files to look for are `EFI/systemd/systemd-bootx64.efi` and the images.

Proven in the VM test `boot-fallback`: with such keys enrolled, `bootctl status` shows `Secure Boot: enabled (user)`.

## dns-02

Done on 2026-12-30. The steps were those of [Turning it on](#turning-it-on), through the JetKVM (`kvm-dns-02`), with these differences:

- The keys (step 1) are made before the pull request that sets `boot.secureBoot.enable` is merged: comin deploys it, and without
  `/var/lib/sbctl` the deployment fails. comin takes the place of the rebuild in step 2.
- The firmware holds the vendor's keys (`SetupMode` is 0, read 2026-12-30), so they have to be cleared (step 3).
- dns-01 serves DNS and DHCP during each reboot. Reboot dns-02 only while dns-01 is up.
- dns-02 reboots itself at 04:30 on even days when a new kernel waits. If the steps are not finished before that, hold it with
  `sudo systemctl stop auto-reboot.timer`; the next boot starts the timer again.

- [x] Room on the 1 GiB ESP for Limine's files beside systemd-boot's: 909 MiB free, and the kernels and initrds of all 20 generations are
  6 files, 170 MiB (2026-12-30).
- [x] Keys made (the owner, 2026-12-30): `/var/lib/sbctl/keys` has `db`, `KEK` and `PK`.
- [x] After the deployment (2026-12-30) `sudo sbctl verify` shows `EFI/limine/BOOTX64.EFI` signed, and `bootctl status` lists Limine as the first entry
  in the boot order.
- [x] The boot at the end of step 3 (2026-12-30), still with Secure Boot off, went through Limine: `bootctl status` names it as the current boot loader. The keys were
  enrolled after that; `sbctl list-enrolled-keys` lists ours and Microsoft's. `Linux Boot Manager` (systemd-boot) in the firmware's boot
  menu is a way back only while the disk is plain; after that, step 12 of [the encryption](disk-encryption.md#dns-02).
- [x] `bootctl status` shows `Secure Boot: enabled (user)` (2026-12-30). After `enroll-keys` the firmware stayed in setup mode until the next reboot.

## Turning it on

The owner runs these on the machine, in order (`<host>` is the machine's name). Each step is safe to stop after: until Secure Boot is switched on in
the firmware (step 5), the machine boots as before.

1. Create the keys, once, before the first rebuild with Secure Boot on (the rebuild fails without them and leaves the
   running system as it was; comin's automatic deploy fails the same way until they exist):

   ```fish
   sudo nix --extra-experimental-features 'nix-command flakes' run nixpkgs#sbctl -- create-keys
   ```

2. Rebuild, then check that `EFI/limine/BOOTX64.EFI` is signed:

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

Set `mySystem.boot.limine.windowsEsp` to the partition UUID of Windows' own ESP ([Limine](../limine.md)). Its boot manager is signed by Microsoft, whose
keys are enrolled, so it starts with Secure Boot on; nothing is copied.
