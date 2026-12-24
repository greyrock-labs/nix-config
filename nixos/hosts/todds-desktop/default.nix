{ ... }:
{
  imports = [
    ./hardware.nix
    ./disko.nix
  ];

  mySystem = {
    boot.enable = true;
    boot.splash.enable = true;
    boot.secureBoot.enable = true;
    desktop.plasma.enable = true;
    hardware.nvidia.enable = true;

    coolercontrol = {
      settingsDir = ./coolercontrol;
      it87.enable = true;
    };

    traits = {
      desktop = true;
      gaming = true;
      ffxiv = true;
      fingerprint = true;
      coolercontrol = true;
      openrgb = true;
      onePassword = true;
      comin = true;
      nodeExporter = true;
      homeBackup = true;
      sshServer = true;
      wakeOnLan = true;
      keychron = true;
    };
  };

  # The BIOS claims the ACPI resources of the ITE Super I/O chip; the it87 driver needs this.
  boot.kernelParams = [ "acpi_enforce_resources=lax" ];

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
