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

    # The driver does not zero system memory before handing it to the GPU (CachyOS's modprobe.d/nvidia.conf); faster
    # allocations, at the cost of stale data in them, which only matters on a shared machine.
    boot.extraModprobeConfig = "options nvidia NVreg_InitializeSystemMemoryAllocations=0";

    hardware.graphics = {
      enable = true;
      # 32-bit graphics for Wine and Proton
      enable32Bit = true;
    };
  };
}
