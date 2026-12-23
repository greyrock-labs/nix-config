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
    boot.splash.enable = true;
    # Off until the machine has its own keys in /var/lib/sbctl, made after the first boot (docs/migration/secure-boot.md).
    boot.secureBoot.enable = false;
    desktop.plasma.enable = true;
    hardware.nvidia.enable = true;

    # A copy of todds-desktop's settings to start from. The fans are on other headers and the graphics card differs, so set
    # them right in the UI after the install and copy /etc/coolercontrol/config.toml and config-ui.json back here.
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
    };
  };

  # The BIOS claims the ACPI resources of the ITE Super I/O chip; the it87 driver needs this.
  boot.kernelParams = [ "acpi_enforce_resources=lax" ];

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
