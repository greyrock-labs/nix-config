{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cfg = config.mySystem;
in
{
  config = lib.mkIf cfg.traits.gaming {
    programs.steam = {
      enable = true;
      protontricks.enable = true;
    };

    # The controller and VR udev rules the CachyOS `steam-devices` package carried
    hardware.steam-hardware.enable = true;

    programs.gamescope.enable = true;

    # The launcher downloads its own Wine, DXVK and .NET builds, which are ordinary dynamically linked binaries that
    # expect a conventional library path; nix-ld provides one.
    programs.nix-ld = {
      enable = true;
      libraries = with pkgs; [
        alsa-lib
        fontconfig
        freetype
        gnutls
        icu
        libGL
        libpulseaudio
        libsecret
        libunwind
        libxkbcommon
        openssl
        sdl3
        stdenv.cc.cc.lib
        vulkan-loader
        zlib
        # Every X library Wine's display driver (winex11.so) loads. libxrender is the one that bit: without it
        # Wine cannot create layered (translucent, topmost) windows, and ACT died with "Error creating window handle".
        libx11
        libxcomposite
        libxcursor
        libxext
        libxfixes
        libxi
        libxinerama
        libxrandr
        libxrender
        libxxf86vm
      ];
    };

    # No system Wine: it is not in the binary cache (a source build of Wine fills a CI runner's disk), and every
    # launcher here brings its own runner (XIVLauncher downloads Wine, Steam has Proton, Lutris and Heroic fetch theirs).
    environment.systemPackages = with pkgs; [
      discord
      goverlay
      heroic
      lutris
      mangohud
      umu-launcher
      winetricks
      inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.xivlauncher-rb
    ];
  };
}
