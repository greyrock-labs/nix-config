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

    # Taken from Jovian-NixOS (SteamOS on NixOS). Proton uses /dev/ntsync for Windows sync primitives when it exists;
    # the kernel ships the module but nothing loads it on its own.
    boot.kernelModules = [ "ntsync" ];

    # SteamOS's kernel settings (holo-config-kernel, via Jovian). vm.max_map_count is left at the NixOS default
    # (1048576), which is already high enough.
    boot.kernel.sysctl = {
      # A game that trips a split lock is not slowed down on purpose (the 9800X3D detects bus locks).
      "kernel.split_lock_mitigate" = 0;
      # Avoids connection failures on networks that block ICMP (ValveSoftware/SteamOS#1006).
      "net.ipv4.tcp_mtu_probing" = 1;
      # Games killed and restarted quickly can reuse their TCP port instead of waiting 60 seconds.
      "net.ipv4.tcp_fin_timeout" = 5;
    };

    # The sched_ext scheduler SteamOS runs (scx_lavd, built for interactive and gaming loads). If it fails, the
    # kernel falls back to its default scheduler by itself.
    services.scx-loader = {
      enable = true;
      config.default_sched = "scx_lavd";
    };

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
    environment.systemPackages =
      with pkgs;
      [
        goverlay
        heroic
        lutris
        mangohud
        umu-launcher
        winetricks
      ]
      ++
        lib.optional cfg.traits.ffxiv
          inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.xivlauncher-rb;
  };
}
