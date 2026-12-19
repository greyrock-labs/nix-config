{ config, lib, ... }:
let
  cfg = config.mySystem.boot;
in
{
  options.mySystem.boot.enable = lib.mkEnableOption "systemd-boot on UEFI";

  config = lib.mkIf cfg.enable {
    boot.loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
  };
}
