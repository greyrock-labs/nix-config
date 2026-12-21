{ ... }:
{
  imports = [
    ./hardware.nix
    ./disko.nix
  ];

  mySystem = {
    boot.enable = true;
    boot.splash.enable = true;
    # Installed with this off (lanzaboote needs the machine's own keys in /var/lib/sbctl, made after the first boot);
    # on since 2026-12-21, as on the desktop (docs/migration/secure-boot.md).
    boot.secureBoot.enable = true;
    # The AX211 finds no 6 GHz network on the LTS kernel (6.18; a root scan of the AP's announced 6 GHz channel hears
    # nothing) while it joined 6 GHz under CachyOS's current kernel the same day, on the same firmware file.
    boot.latestKernel.enable = true;
    desktop.plasma.enable = true;
    hardware.intel.enable = true;

    traits = {
      fingerprint = true;
      onePassword = true;
      comin = true;
      homeBackup = true;
      sshServer = true;
      wakeOnLan = true;
      firefoxAutostart = true;
    };
  };

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
