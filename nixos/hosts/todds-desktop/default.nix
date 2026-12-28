{ ... }:
{
  imports = [
    ./hardware.nix
    ./disko.nix
  ];

  mySystem = {
    boot.enable = true;
    # Partition 1 of the Windows disk
    boot.limine.windowsEsp = "62bed647-8ec0-4cf1-afa5-5283f4406fa7";
    boot.splash.enable = true;
    boot.secureBoot.enable = true;
    desktop.plasma.enable = true;
    hardware.nvidia.enable = true;

    coolercontrol = {
      settingsDir = ./coolercontrol;
      it87.enable = true;
    };

    # Lenovo 500: a colour and an infrared sensor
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
      discordPhoenix = true;
      keychron = true;
      videoWallpaper = true;
    };
  };

  # The BIOS claims the ACPI resources of the ITE Super I/O chip; the it87 driver needs this.
  boot.kernelParams = [ "acpi_enforce_resources=lax" ];

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
