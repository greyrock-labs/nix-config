{ config, lib, ... }:
{
  # Options shared by every module. Feature modules add their own `mySystem.<area>.enable`.
  options.mySystem = {
    user.name = lib.mkOption {
      type = lib.types.str;
      default = "todd";
      description = "The primary user of the machine: on a desktop, the person who sits at it.";
    };
    admin.name = lib.mkOption {
      type = lib.types.str;
      default = "todd";
      description = ''
        Who administers the machine. The SSH keys log in as this account; on a machine whose primary user is someone else
        it is a second account, without a home configuration.
      '';
    };

    # What differs between machines. Modules test a trait, never the hostname.
    traits = {
      # The machine's kind; exactly one is set. Desktops follow the newest kernel, servers the LTS one.
      desktop = lib.mkEnableOption "a desktop: a machine someone sits at";
      server = lib.mkEnableOption "a server: a headless machine";
      gaming = lib.mkEnableOption "the gaming stack";
      ffxiv = lib.mkEnableOption "FFXIV: the launcher, its helper scripts and window rules (needs `gaming`)";
      faceUnlock = lib.mkEnableOption "face unlock for the lock screen, the login screen and polkit (needs an infrared webcam, `mySystem.faceUnlock.camera`)";
      coolercontrol = lib.mkEnableOption "fan control with CoolerControl";
      openrgb = lib.mkEnableOption "OpenRGB lighting control";
      onePassword = lib.mkEnableOption "the 1Password desktop app and its SSH agent";
      comin = lib.mkEnableOption "comin: pulling main of the repository and switching to it (never reboots)";
      openbaoAgent = lib.mkEnableOption "the OpenBao agent: rendering this host's secrets with its own AppRole";
      sops = lib.mkEnableOption "reading this host's secrets from the sops files of this repository, with its own age key";
      sshServer = lib.mkEnableOption "key-only SSH logins for the administrator";
      wakeOnLan = lib.mkEnableOption "waking from a magic packet on the wired network";
      homeBackup = lib.mkEnableOption "a daily restic backup of /home to this machine's own bucket on the NAS";
      discord = lib.mkEnableOption "Discord's Electron client, started at login";
      discordPhoenix = lib.mkEnableOption "Discord Phoenix, Discord's Rust client, started at login (early access needs Nitro)";
      firefoxAutostart = lib.mkEnableOption "starting Firefox at login";
      keychron = lib.mkEnableOption "configuring a Keychron keyboard with Keychron Launcher in Chrome";
      videoWallpaper = lib.mkEnableOption "videos as the wallpaper of the desktop and the lock screen (needs `mySystem.desktop.plasma`)";
    };
  };

  config.assertions = [
    {
      assertion = config.mySystem.traits.ffxiv -> config.mySystem.traits.gaming;
      message = "mySystem.traits.ffxiv needs mySystem.traits.gaming (nix-ld's libraries, Steam and umu).";
    }
    {
      assertion = config.mySystem.traits.videoWallpaper -> config.mySystem.desktop.plasma.enable;
      message = "mySystem.traits.videoWallpaper needs mySystem.desktop.plasma.enable (it is a Plasma wallpaper plugin).";
    }
    {
      assertion = config.mySystem.traits.desktop != config.mySystem.traits.server;
      message = "Set exactly one of mySystem.traits.desktop and mySystem.traits.server.";
    }
  ];
}
