{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.hardware.intel;
in
{
  options.mySystem.hardware.intel.enable =
    lib.mkEnableOption "Intel integrated graphics (media and Vulkan drivers) and Intel's low power mode daemon";

  config = lib.mkIf cfg.enable {
    hardware.graphics = {
      enable = true;
      # 32-bit graphics for Wine and Steam, as on the old install (lib32-mesa, lib32-vulkan-intel)
      enable32Bit = true;
      extraPackages = with pkgs; [
        # VA-API video decoding and encoding (the iHD driver) and oneVPL for Gen12 and later
        intel-media-driver
        vpl-gpu-rt
      ];
    };

    # Saves power when the machine is nearly idle by running on the power-efficient cores only (Intel's description:
    # "optimizes active idle power"); enabled on the old install (intel_lpmd.service).
    services.intel-lpmd.enable = true;
  };
}
