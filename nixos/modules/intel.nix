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
    lib.mkEnableOption "Intel integrated graphics (media and Vulkan drivers)";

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

    # No intel-lpmd: it ships configurations for newer Intel generations only and exits on Alder Lake (seen on the
    # workstation, 2026-12-21: it looked for intel_lpmd_config_F6_M154.xml, found none and stopped).
  };
}
