{ config, lib, ... }:
{
  # Every query Blocky answers, from the journal to the cluster's VictoriaLogs. While that is away the entries wait on the
  # disk. Now and then the newest entry goes only with the next one (vectordotdev/vector#26523).
  config = lib.mkIf config.mySystem.traits.dnsNode {
    services.vector = {
      enable = true;
      journaldAccess = true;
      settings = {
        sources.blocky_journal = {
          type = "journald";
          include_units = [ "blocky" ];
        };
        # Blocky's own messages are in the journal only.
        transforms.queries = {
          type = "remap";
          inputs = [ "blocky_journal" ];
          drop_on_abort = true;
          drop_on_error = true;
          source = ''
            entry = object!(parse_json!(.message))
            if !exists(entry.question_name) { abort }
            name = replace(string!(entry.question_name), r'\.$', "")
            . = {
              "timestamp": .timestamp,
              "node": "${config.networking.hostName}",
              "app": "blocky",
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
            . = compact(.)
          '';
        };
        sinks.victorialogs = {
          type = "http";
          inputs = [ "queries" ];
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
