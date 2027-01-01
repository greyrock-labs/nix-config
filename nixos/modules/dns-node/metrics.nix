{ config, lib, ... }:
let
  cfg = config.mySystem.dnsNode;
  port = 9153;
  parts = {
    dnsdist = "http://127.0.0.1:8083/metrics";
    blocky = "http://127.0.0.1:4000/metrics";
    knot = "http://127.0.0.1:8453/metrics/prometheus";
    bind = "http://127.0.0.1:${toString config.services.prometheus.exporters.bind.port}/metrics";
  };
in
{
  # The metrics of all four parts on one port that serves nothing else. Their own ports can also change settings, so those
  # stay on loopback. Blocky and the BIND exporter both have Go's metrics, so each part's get the label `part`.
  config = lib.mkIf config.mySystem.traits.dnsNode {
    mySystem.monitoring.ports = [ port ];

    services.vector.settings = {
      sources =
        lib.mapAttrs' (
          part: url:
          lib.nameValuePair "${part}_metrics" {
            type = "prometheus_scrape";
            endpoints = [ url ];
            scrape_interval_secs = 15;
            scrape_timeout_secs = 10;
          }
        ) parts
        // {
          vector_metrics.type = "internal_metrics";
        };
      transforms = lib.mapAttrs' (
        part: _:
        lib.nameValuePair "${part}_labelled" {
          type = "remap";
          inputs = [ "${part}_metrics" ];
          source = ''.tags.part = "${part}"'';
        }
      ) parts;
      sinks.prometheus = {
        type = "prometheus_exporter";
        inputs = [ "vector_metrics" ] ++ map (part: "${part}_labelled") (lib.attrNames parts);
        address = "${cfg.address}:${toString port}";
        # A part that stopped is gone at the first sweep after its metrics are this old, and does not stand still. A sweep
        # comes with the next metric that arrives, this long after the last one, so it can take twice this and a little more. It has to be longer than the scrape interval.
        flush_period_secs = 35;
      };
    };

    # Vector's unit gives up after five failed starts in ten seconds.
    systemd.services.vector = {
      unitConfig.StartLimitIntervalSec = lib.mkForce 0;
      serviceConfig.RestartSec = "5s";
    };
  };
}
