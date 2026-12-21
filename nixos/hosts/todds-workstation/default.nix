{ ... }:
{
  imports = [
    ./hardware.nix
    ./disko.nix
  ];

  mySystem = {
    boot.enable = true;
    boot.splash.enable = true;
    # Off for the install: lanzaboote needs the machine's own keys in /var/lib/sbctl, which are created after the
    # first boot. Turned on afterwards as on the desktop (docs/migration/secure-boot.md).
    boot.secureBoot.enable = false;
    desktop.plasma.enable = true;
    hardware.intel.enable = true;

    traits = {
      fingerprint = true;
      onePassword = true;
      autoUpgrade = true;
      homeBackup = true;
      sshServer = true;
      wakeOnLan = true;
      firefoxAutostart = true;
    };
  };

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
