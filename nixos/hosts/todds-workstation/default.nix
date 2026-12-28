{ ... }:
{
  imports = [
    ./hardware.nix
    ./disko.nix
  ];

  mySystem = {
    boot.enable = true;
    boot.splash.enable = true;
    # Installed with this off (Secure Boot needs the machine's own keys in /var/lib/sbctl, made after the first boot);
    # on since 2026-12-21, as on the desktop (docs/migration/secure-boot.md).
    boot.secureBoot.enable = true;
    desktop.plasma.enable = true;
    hardware.intel.enable = true;

    traits = {
      desktop = true;
      fingerprint = true;
      onePassword = true;
      comin = true;
      nodeExporter = true;
      homeBackup = true;
      sshServer = true;
      wakeOnLan = true;
      discordPhoenix = true;
      keychron = true;
      firefoxAutostart = true;
    };
  };

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
