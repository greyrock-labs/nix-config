{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem;
  user = cfg.user.name;
in
{
  config = lib.mkIf cfg.traits.openrgb {
    # SMBus access for the RAM and motherboard controllers (loads i2c-dev)
    hardware.i2c.enable = true;
    users.users.${user}.extraGroups = [ config.hardware.i2c.group ];
    environment.systemPackages = [ pkgs.openrgb-with-all-plugins ];
    services.udev.packages = [ pkgs.openrgb-with-all-plugins ];

    # The motherboard resets its own lighting on resume and the controllers are only detected at start, so the
    # user's openrgb service (home-manager) is restarted after every sleep. The delay gives the board time to
    # finish its own wake-up routine. `restart`, not `try-restart`: a service that was quit from its tray icon (a clean
    # exit, so Restart=on-failure leaves it stopped) still comes back and reapplies the profile.
    systemd.services.openrgb-resume = {
      description = "Restart OpenRGB after resume";
      after = [
        "suspend.target"
        "hibernate.target"
        "hybrid-sleep.target"
        "suspend-then-hibernate.target"
      ];
      wantedBy = [
        "suspend.target"
        "hibernate.target"
        "hybrid-sleep.target"
        "suspend-then-hibernate.target"
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStartPre = "${pkgs.coreutils}/bin/sleep 3";
        ExecStart = "${config.systemd.package}/bin/systemctl --machine=${user}@.host --user restart openrgb.service";
      };
    };
  };
}
