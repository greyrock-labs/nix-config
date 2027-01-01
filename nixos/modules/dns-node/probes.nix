{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.dnsNode;
  metricsDir = "/run/dns-probes";
  copied = lib.attrNames (lib.filterAttrs (_: zone: !zone.master) config.services.bind.zones);
  probes = pkgs.writeShellApplication {
    name = "dns-probes";
    runtimeInputs = [
      config.services.bind.package
      pkgs.coreutils
      pkgs.dig
      pkgs.gnugrep
      pkgs.gnused
    ]
    ++ lib.optionals cfg.announce [
      pkgs.frr
      pkgs.jq
    ];
    text = builtins.readFile ./probes.sh;
  };
in
{
  # Once a minute, for the metrics only: whether Blocky filters as it should, until when each copied zone is good, and
  # whether the BGP sessions stand. None of it withdraws the shared address: without internet the public name fails on every
  # node, once Knot's old answer is a day old.
  config = lib.mkIf config.mySystem.traits.dnsNode {
    systemd.services.dns-probes = {
      description = "Probe the filter, the copied zones and BGP";
      startLimitIntervalSec = 0;
      serviceConfig = {
        Type = "oneshot";
        TimeoutStartSec = 50;
        ExecStart = lib.escapeShellArgs (
          [
            (lib.getExe probes)
            "${metricsDir}/probes.prom"
            cfg.blockedName
            cfg.publicName
            (lib.optionalString cfg.announce (toString (lib.attrNames config.mySystem.bgp.neighbors)))
          ]
          ++ copied
        );
        # Nothing rather than what an earlier run found.
        ExecStopPost = pkgs.writeShellScript "dns-probes-stopped" ''
          [ "$SERVICE_RESULT" = success ] || rm -f ${metricsDir}/probes.prom
        '';
      };
    };
    systemd.timers.dns-probes = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "30s";
        OnUnitInactiveSec = "1m";
        AccuracySec = "1s";
      };
    };
    services.prometheus.exporters.node.extraFlags = [ "--collector.textfile.directory=${metricsDir}" ];
    systemd.tmpfiles.rules = [ "d ${metricsDir} 0755 root root -" ];
  };
}
