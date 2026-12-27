{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  config = lib.mkIf config.mySystem.traits.videoWallpaper {
    # The wallpaper type "Smart Video Wallpaper Reborn" for the desktop and the lock screen. Which videos it plays is set in
    # Plasma, per user.
    environment.systemPackages = [
      inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.smart-video-wallpaper-reborn
      # QtMultimedia for the lock screen's greeter; plasmashell's own wrapper already has it.
      pkgs.kdePackages.qtmultimedia
    ];

    # Qt decodes on the processor's AMD graphics and the NVIDIA card displays. NVIDIA cannot import those frames as
    # textures, so Qt logs an EGL error for every frame and copies it instead; this goes straight to the copy
    # (docs/migration/home.md#video-wallpaper). It applies to every Qt program.
    environment.sessionVariables = lib.mkIf config.mySystem.hardware.nvidia.enable {
      QT_DISABLE_HW_TEXTURES_CONVERSION = "1";
    };
  };
}
