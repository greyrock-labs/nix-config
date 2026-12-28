{ ... }:
{
  imports = [
    ./hardware.nix
    ./disko.nix
  ];

  # Andy's desktop: not installed yet. What is still open is in docs/migration/README.md.
  mySystem = {
    # The home configuration is nixos/home/users/andy.nix; `mySystem.admin.name` (todd) is a second account.
    user.name = "andy";

    boot.enable = true;
    boot.loader = "limine";
    # Windows is on another disk: `boot.limine.windowsEsp`, once its partition UUID is read at the install.
    boot.splash.enable = true;
    # Off until the machine has its own keys in /var/lib/sbctl, made after the first boot (docs/migration/secure-boot.md).
    boot.secureBoot.enable = false;
    desktop.plasma.enable = true;
    hardware.nvidia.enable = true;

    # A copy of todds-desktop's settings, only a stand-in: his fans are on other headers and the graphics card differs. After
    # the install they are replaced by the settings of FanControl on his Windows partition (docs/migration/README.md).
    coolercontrol = {
      settingsDir = ./coolercontrol;
      it87.enable = true;
    };

    # Assumed to be the Lenovo 500 of todds-desktop; check with `lsusb` at the install. Until the id fits, only the password works.
    faceUnlock.camera = "usb:17ef:482f";

    traits = {
      desktop = true;
      gaming = true;
      ffxiv = true;
      faceUnlock = true;
      coolercontrol = true;
      openrgb = true;
      onePassword = true;
      comin = true;
      nodeExporter = true;
      homeBackup = true;
      sshServer = true;
      wakeOnLan = true;
    };
  };

  # The BIOS claims the ACPI resources of the ITE Super I/O chip; the it87 driver needs this.
  boot.kernelParams = [ "acpi_enforce_resources=lax" ];

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
