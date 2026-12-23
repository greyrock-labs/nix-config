{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.boot;
in
{
  options.mySystem.boot.secureBoot.enable =
    lib.mkEnableOption "Secure Boot through lanzaboote, signed with the owner's keys in /var/lib/sbctl";

  # lanzaboote replaces the systemd-boot module: it installs systemd-boot itself and signs it and every generation's
  # unified kernel image with the keys in /var/lib/sbctl. The keys are created once on the machine
  # (`sbctl create-keys`) before the first rebuild with this on, and never leave it; enrolling them is in
  # docs/migration/secure-boot.md. systemd-boot options other than the loader settings do not apply under it.
  config = lib.mkIf (cfg.enable && cfg.secureBoot.enable) {
    boot.loader.systemd-boot.enable = lib.mkForce false;
    boot.lanzaboote = {
      enable = true;
      pkiBundle = "/var/lib/sbctl";
      # comin adds a generation to the system profile for every deployment (nixos/modules/comin.nix); without a
      # limit their signed images would fill the 4G ESP.
      configurationLimit = 10;
    };
    environment.systemPackages = [ pkgs.sbctl ];
  };
}
