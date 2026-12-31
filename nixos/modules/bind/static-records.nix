{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.bind;
  wanted = pkgs.writeText "dns-static.json" (
    builtins.toJSON (import ../../dns-static.nix { addresses = import ../../addresses.nix; })
  );
in
{
  # The static names, put into the primary's zones at every boot and when the list changes (its path is in the unit). And
  # every 15 minutes: when a lease with a static device's name and address ends, Kea deletes the PTR without looking whose
  # it is. A run with nothing to do sends nothing.
  config = lib.mkIf (cfg.enable && cfg.internal.role == "primary") {
    systemd.services.dns-static = {
      description = "Static names in internal.greyrock.io";
      wantedBy = [ "multi-user.target" ];
      wants = [ "bind.service" ];
      after = [ "bind.service" ];
      path = [
        config.services.bind.package
        pkgs.dig
      ];
      startLimitIntervalSec = 0;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${lib.getExe pkgs.python3} ${./static-records.py} ${wanted} /var/lib/dns-static/applied.json";
        # Reads BIND's session key.
        User = "named";
        Group = "named";
        StateDirectory = "dns-static";
        Restart = "on-failure";
        RestartSec = 30;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };
    systemd.timers.dns-static = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "15min";
        OnUnitInactiveSec = "15min";
      };
    };
  };
}
