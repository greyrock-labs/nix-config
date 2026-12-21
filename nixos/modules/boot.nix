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
  options.mySystem.boot = {
    enable = lib.mkEnableOption "systemd-boot on UEFI";
    splash.enable = lib.mkEnableOption "the NixOS boot splash (Plymouth, the nixos-bgrt theme)";
    secureBoot.enable = lib.mkEnableOption "Secure Boot through lanzaboote, signed with the owner's keys in /var/lib/sbctl";
    latestKernel.enable = lib.mkEnableOption "the newest mainline kernel (linuxPackages_latest) instead of the LTS default";
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      boot.loader = {
        systemd-boot.enable = true;
        efi.canTouchEfiVariables = true;
      };
    })

    # The NixOS default is the LTS kernel. A machine that needs a newer driver than the LTS carries opts in.
    (lib.mkIf cfg.latestKernel.enable {
      boot.kernelPackages = pkgs.linuxPackages_latest;
    })

    # lanzaboote replaces the systemd-boot module: it installs systemd-boot itself and signs it and every generation's
    # unified kernel image with the keys in /var/lib/sbctl. The keys are created once on the machine
    # (`sbctl create-keys`) before the first rebuild with this on, and never leave it; enrolling them is in
    # docs/migration/secure-boot.md. systemd-boot options other than the loader settings do not apply under it.
    (lib.mkIf (cfg.enable && cfg.secureBoot.enable) {
      boot.loader.systemd-boot.enable = lib.mkForce false;
      boot.lanzaboote = {
        enable = true;
        pkiBundle = "/var/lib/sbctl";
      };
      environment.systemPackages = [ pkgs.sbctl ];
    })

    # The firmware's logo with a spinning NixOS logo under it. A quiet console keeps the boot messages off the splash.
    (lib.mkIf cfg.splash.enable {
      boot.plymouth = {
        enable = true;
        theme = "nixos-bgrt";
        themePackages = [ pkgs.nixos-bgrt-plymouth ];
      };
      boot.consoleLogLevel = 3;
      boot.kernelParams = [ "quiet" ];
    })
  ];
}
