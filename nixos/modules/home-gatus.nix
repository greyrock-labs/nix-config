{
  config,
  lib,
  ...
}:
let
  cfg = config.mySystem.homeGatus;
  # The cluster's keys in OpenBao name each host with underscores (resolver_02_home_heartbeat_token).
  key = lib.replaceStrings [ "-" ] [ "_" ] config.networking.hostName;
in
{
  # A Gatus that watches home from outside (the resolvers and public-edge), listening on 127.0.0.1 behind the host's
  # Caddy: Pushover alerts, Alertmanager's Watchdog heartbeat, their credentials and the history in SQLite
  # (/var/lib/private/gatus/gatus.db). A module adds its own port, checks and page settings in services.gatus.settings.
  options.mySystem.homeGatus = {
    enable = lib.mkEnableOption "Gatus with Pushover alerts and home's heartbeat";
    title = lib.mkOption {
      type = lib.types.str;
      default = "Gatus";
      description = "Title of the Pushover messages.";
    };
    heartbeatDescription = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Text of the alert when the heartbeat stops; null uses the default alert's.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.mySystem.traits.openbaoAgent;
        message = "mySystem.homeGatus reads its credentials from OpenBao: set mySystem.traits.openbaoAgent.";
      }
    ];

    services.gatus = {
      enable = true;
      environmentFile = config.mySystem.openbaoAgent.secrets.gatus-env.path;
      settings = {
        web.address = "127.0.0.1";
        storage = {
          type = "sqlite";
          path = "/var/lib/gatus/gatus.db";
        };
        alerting.pushover = {
          application-token = "\${PUSHOVER_TOKEN}";
          user-key = "\${PUSHOVER_USER_KEY}";
          inherit (cfg) title;
          priority = 1;
          resolved-priority = 0;
          default-alert = {
            description = "health-check failed";
            failure-threshold = 3;
            success-threshold = 2;
            send-on-resolved = true;
            minimum-reminder-interval = "1h";
          };
        };
        # The cluster's Watchdog pushes about every 4 minutes to https://status-<host>.greyrock.io, so this fails when
        # the tunnel, home's internet, the cluster or Alertmanager stops.
        external-endpoints = [
          {
            name = "heartbeat";
            group = "home";
            token = "\${HEARTBEAT_TOKEN}";
            heartbeat.interval = "5m";
            alerts = [
              (
                {
                  type = "pushover";
                }
                // lib.optionalAttrs (cfg.heartbeatDescription != null) {
                  description = cfg.heartbeatDescription;
                }
              )
            ];
          }
        ];
      };
    };

    # Read by systemd (EnvironmentFile), so root-only. Pushover's application token is the Gatus app's, which every Gatus
    # uses. The three paths are the cluster's: a host's policy allows them through its entry in home-ops
    # scripts/openbao/nixos_hosts.yaml.
    mySystem.openbaoAgent.secrets.gatus-env = {
      template = ''
        HEARTBEAT_TOKEN={{ with secret "kv/data/cluster/gatus" }}{{ index .Data.data "${key}_home_heartbeat_token" }}{{ end }}
        PUSHOVER_TOKEN={{ with secret "kv/data/cluster/pushover-gatus" }}{{ .Data.data.password }}{{ end }}
        PUSHOVER_USER_KEY={{ with secret "kv/data/cluster/pushover" }}{{ .Data.data.userkey_todd }}{{ end }}
      '';
      units = [ "gatus.service" ];
    };
  };
}
