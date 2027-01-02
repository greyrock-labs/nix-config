{ config, lib, ... }:
let
  addresses = import ../../addresses.nix;
in
{
  # The journal, and in it every query Blocky answers, to the cluster's VictoriaLogs. While that is away the entries wait on
  # the disk. Now and then the newest entry goes only with the next one (vectordotdev/vector#26523).
  config = lib.mkIf config.mySystem.traits.dnsNode {
    # Its name is the cluster's, which cannot answer for it while its BIND is away.
    networking.hosts.${addresses.envoyInternal} = [ "logs-insert.greyrock.io" ];

    services.vector = {
      enable = true;
      journaldAccess = true;
      settings = {
        sources.journal = {
          type = "journald";
          # Also what came just before a reboot.
          current_boot_only = false;
        };
        transforms.entries = {
          type = "remap";
          inputs = [ "journal" ];
          drop_on_abort = true;
          drop_on_error = true;
          source = ''
            unit = string(._SYSTEMD_UNIT) ?? string(.SYSLOG_IDENTIFIER) ?? "kernel"
            app = replace(unit, r'\.service$', "")
            entry = {}
            if app == "blocky" { entry = object(parse_json(string!(.message)) ?? {}) ?? {} }
            # The minute's probes (probes.sh), at an address from a range for documentation, which nobody has.
            if entry.client_ip == "192.0.2.53" { abort }
            if exists(entry.question_name) {
              name = replace(string!(entry.question_name), r'\.$', "")
              . = {
                "timestamp": .timestamp,
                "node": "${config.networking.hostName}",
                "app": app,
                "message": join!([entry.client_ip, entry.question_type, name, entry.response_type], " "),
                "client_ip": entry.client_ip,
                "question_name": name,
                "question_type": entry.question_type,
                "answer": entry.answer,
                "response_code": entry.response_code,
                "response_type": entry.response_type,
                "response_reason": entry.response_reason,
                "duration_ms": entry.duration_ms
              }
            } else {
              . = {
                "timestamp": .timestamp,
                "node": "${config.networking.hostName}",
                "app": app,
                "message": .message,
                "priority": .PRIORITY
              }
            }
            . = compact(.)
          '';
        };
        # Only so that Vector counts the queries apart from the rest, which would hide that none come.
        transforms.kinds = {
          type = "route";
          inputs = [ "entries" ];
          route.queries = "exists(.question_name)";
        };
        sinks.victorialogs = {
          type = "http";
          inputs = [
            "kinds.queries"
            "kinds._unmatched"
          ];
          uri = "https://logs-insert.greyrock.io/insert/jsonline?_stream_fields=node,app&_msg_field=message&_time_field=timestamp";
          compression = "gzip";
          encoding.codec = "json";
          framing.method = "newline_delimited";
          healthcheck.enabled = false;
          # The place in the journal moves on only when the entries are in the buffer on the disk.
          acknowledgements.enabled = true;
          buffer = {
            type = "disk";
            max_size = 1073741824;
            when_full = "drop_newest";
          };
        };
      };
    };
  };
}
