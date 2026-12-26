{
  config,
  lib,
  pkgs,
  traits,
  ...
}:
let
  # Autostart entries owned by this configuration, named nix-* so an application that writes its own entry (Discord
  # writes its unwrapped binary's store path, which fails outside the wrapper) cannot replace them. Each of these
  # allows one running instance, so an entry the application still writes itself only starts nothing.
  autostart =
    name: entry:
    let
      item = pkgs.makeDesktopItem {
        name = "nix-${name}";
        desktopName = entry.name;
        inherit (entry) exec icon;
      };
    in
    "${item}/share/applications/nix-${name}.desktop";
in
{
  options.myHome.onePassword = lib.mkEnableOption "the 1Password SSH agent, for a user whose modules use it (shell.nix, private.nix)";
  options.myHome.autostart = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          name = lib.mkOption {
            type = lib.types.str;
            description = "Name shown in System Settings.";
          };
          icon = lib.mkOption {
            type = lib.types.str;
            description = "Icon name, as in the application's own menu entry.";
          };
          exec = lib.mkOption {
            type = lib.types.str;
            description = "Command to start.";
          };
        };
      }
    );
    default = { };
    example = {
      discord = {
        name = "Discord";
        icon = "discord";
        exec = "discord";
      };
    };
    description = "Applications started at login.";
  };

  config = {
    myHome.autostart = {
      nextcloud = {
        name = "Nextcloud";
        icon = "com.nextcloud.desktopclient.nextcloud";
        exec = "nextcloud --background";
      };
      discord = {
        name = "Discord";
        icon = "discord";
        exec = "discord";
      };
      signal = {
        name = "Signal";
        icon = "signal-desktop";
        exec = "signal-desktop --start-in-tray";
      };
    }
    // lib.optionalAttrs traits.firefoxAutostart {
      firefox = {
        name = "Firefox";
        icon = "firefox";
        exec = "firefox";
      };
    }
    // lib.optionalAttrs traits.onePassword {
      "1password" = {
        name = "1Password";
        icon = "1password";
        exec = "1password --silent";
      };
    };

    xdg.autostart = {
      enable = true;
      entries = lib.mapAttrsToList autostart config.myHome.autostart;
    };

    # OpenRGB runs as a user service so it can talk to the session; the system side (i2c, udev rules, the restart after
    # resume) is nixos/modules/openrgb.nix.
    systemd.user.services.openrgb = lib.mkIf traits.openrgb {
      Unit = {
        Description = "OpenRGB";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${lib.getExe pkgs.openrgb-with-all-plugins} --startminimized";
        Restart = "on-failure";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    # The service already starts OpenRGB. When its window was open at logout, Plasma restored a second copy at the next
    # login; both then wrote to the same I2C chips at once.
    programs.plasma.session.sessionRestore.excludeApplications = lib.mkIf traits.openrgb [
      "org.openrgb.OpenRGB.desktop"
    ];

    # KWin window rules. The FFXIV rules (fullscreen forced on) only exist on machines with the ffxiv trait; the Firefox rule is for
    # every machine.
    xdg.configFile."kwinrulesrc".text =
      lib.optionalString traits.ffxiv ''
        [45a3f37b-58fa-4532-9b57-e970949a6d1d]
        Description=FFXIV Benchmark (Proton)
        fullscreen=true
        fullscreenrule=2
        wmclass=steam_app_ffxivbench
        wmclassmatch=1

        [e62ebbe0-d180-4ae3-92f0-2cacef0f4bbf]
        Description=FFXIV Game
        fullscreen=true
        fullscreenrule=2
        wmclass=ffxiv_dx11.exe
        wmclassmatch=1

      ''
      + ''
        [1a7c2f4e-5b0d-4c1e-9a53-0f6d2b8e7c31]
        Description=Firefox: allow focus when launched from a terminal
        fsplevel=0
        fsplevelrule=2
        wmclass=firefox
        wmclasscomplete=false
        wmclassmatch=2

        [General]
        Order=${lib.optionalString traits.ffxiv "e62ebbe0-d180-4ae3-92f0-2cacef0f4bbf,45a3f37b-58fa-4532-9b57-e970949a6d1d,"}1a7c2f4e-5b0d-4c1e-9a53-0f6d2b8e7c31
      '';
  };
}
