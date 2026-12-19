{ config, lib, ... }:
let
  cfg = config.mySystem.hardware.nvidia;
in
{
  options.mySystem.hardware.nvidia.enable = lib.mkEnableOption "the NVIDIA open kernel module";

  config = lib.mkIf cfg.enable {
    services.xserver.videoDrivers = [ "nvidia" ];

    hardware.nvidia = {
      open = true;
      modesetting.enable = true;
    };

    hardware.graphics = {
      enable = true;
      # 32-bit graphics for Wine and Proton
      enable32Bit = true;
    };
  };
}
