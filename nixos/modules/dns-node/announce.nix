{
  config,
  lib,
  pkgs,
  ...
}:
let
  addresses = import ../../addresses.nix;
  cfg = config.mySystem.dnsNode;
  metricsDir = "/run/dns-shared";
  check = pkgs.writeShellApplication {
    name = "dns-shared-address";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.dig
      pkgs.gnugrep
      pkgs.iproute2
    ];
    text = builtins.readFile ./shared-address.sh;
  };
in
{
  # The address all DNS nodes share. FRR announces it while this host has it, and dns-shared-address.service gives the host
  # the address while every part of the node answers. Without `announce` the service only looks, for the metrics.
  config = lib.mkIf config.mySystem.traits.dnsNode {
    mySystem = lib.mkIf cfg.announce {
      traits.bgp = true;
      bgp = {
        asn = 64517;
        routerId = cfg.address;
        networks = [ "${addresses.dnsShared}/32" ];
        neighbors = addresses.bgpNeighbors.office-crs309;
        importCheck = true;
        # Without power the node is out after 9 seconds.
        timers = {
          keepalive = 3;
          hold = 9;
        };
      };
    };

    systemd.services.dns-shared-address = {
      description = "Whether this node answers, and the shared DNS address while it does";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      startLimitIntervalSec = 0;
      serviceConfig = {
        ExecStart = lib.escapeShellArgs [
          (lib.getExe check)
          addresses.dnsShared
          "${metricsDir}/dns.prom"
          cfg.blockedName
          (if cfg.announce then "1" else "0")
        ];
        # Whatever ended it, nobody looks any more, so the address goes, and the metrics say so.
        ExecStopPost = [
          "-${lib.getExe' pkgs.iproute2 "ip"} address flush dev dns-shared"
          "-${pkgs.writeShellScript "dns-shared-address-stopped" ''
            printf 'dns_shared_address_wanted ${
              if cfg.announce then "1" else "0"
            }\ndns_shared_address_announced 0\n' >${metricsDir}/dns.prom.tmp
            ${lib.getExe' pkgs.coreutils "mv"} ${metricsDir}/dns.prom.tmp ${metricsDir}/dns.prom
          ''}"
        ];
        Restart = "always";
        RestartSec = 2;
      };
    };

    # Its own directory, as in ../reboot.nix.
    services.prometheus.exporters.node.extraFlags = [ "--collector.textfile.directory=${metricsDir}" ];
    systemd.tmpfiles.rules = [ "d ${metricsDir} 0755 root root -" ];
  };
}
