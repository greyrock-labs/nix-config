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
    enable = lib.mkEnableOption "a boot loader on UEFI";
    loader = lib.mkOption {
      type = lib.types.enum [
        "systemd-boot"
        "limine"
      ];
      default = "systemd-boot";
      description = ''
        The boot loader. Machines move to Limine one at a time (docs/limine.md); it becomes the default once all have.
      '';
    };
    splash.enable = lib.mkEnableOption "the NixOS boot splash (Plymouth, the nixos-bgrt theme)";
    # Desktops follow the newest kernel for current drivers (the workstation's AX211 found no 6 GHz network on the
    # LTS kernel); servers stay on the NixOS default LTS kernel.
    latestKernel.enable = lib.mkOption {
      type = lib.types.bool;
      default = config.mySystem.traits.desktop;
      defaultText = lib.literalExpression "config.mySystem.traits.desktop";
      description = "Whether to boot the newest mainline kernel (linuxPackages_latest) instead of the LTS default.";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      boot.loader = {
        systemd-boot.enable = cfg.loader == "systemd-boot";
        efi.canTouchEfiVariables = true;
      };
    })

    # The NixOS default is the LTS kernel; desktops opt out of it (see the option).
    (lib.mkIf cfg.latestKernel.enable {
      boot.kernelPackages = pkgs.linuxPackages_latest;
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
