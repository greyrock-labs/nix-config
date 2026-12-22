{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.dns;
  host = config.networking.hostName;
  secrets = config.mySystem.openbaoAgent.secrets;
  port = 8091;
in
{
  # dns-sync on the Technitium cluster primary (dns-01 only; dns-02 gets the records by zone transfer): every NetBox IP
  # address with a dns_name in internal.greyrock.io becomes an A or AAAA record and a PTR. home-ops
  # docker/dns-01/02-technitium/dns-sync.py, unchanged; README "DNS from NetBox". Syncs at start, every 15 minutes and on
  # NetBox's signed webhook at https://<host>-dns-sync.greyrock.io/hook, through Traefik.
  options.mySystem.traits.dnsSync = lib.mkEnableOption "dns-sync: internal.greyrock.io from NetBox, on the Technitium cluster primary";

  config = lib.mkIf config.mySystem.traits.dnsSync {
    assertions = [
      {
        assertion = config.mySystem.traits.dns;
        message = "mySystem.traits.dnsSync needs mySystem.traits.dns.";
      }
    ];

    systemd.services.dns-sync = {
      description = "internal.greyrock.io from NetBox (dns-sync)";
      wantedBy = [ "multi-user.target" ];
      wants = [
        "network-online.target"
        "technitium-dns-server.service"
      ];
      after = [
        "network-online.target"
        "technitium-dns-server.service"
      ];
      environment = {
        LISTEN = "${cfg.address}:${toString port}";
        TECHNITIUM_URL = "http://${cfg.address}:5380";
        PYTHONDONTWRITEBYTECODE = "1";
      };
      serviceConfig = {
        ExecStart = "${pkgs.python3}/bin/python3 ${./dns-sync.py}";
        EnvironmentFile = secrets.dns-sync-env.path;
        DynamicUser = true;
        Restart = "always";
        RestartSec = 15;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };

    services.traefik.dynamicConfigOptions.http = {
      routers.dns-sync = {
        rule = "Host(`${host}-dns-sync.greyrock.io`) && Path(`/hook`)";
        entryPoints = [ "websecure" ];
        service = "dns-sync";
      };
      services.dns-sync.loadBalancer.servers = [ { url = "http://${cfg.address}:${toString port}"; } ];
    };

    # Its own read-only NetBox token and webhook secret, and the API token of the Technitium user dns-sync (Modify on
    # internal.greyrock.io and the reverse zones only).
    mySystem.openbaoAgent.secrets.dns-sync-env = {
      template = ''
        {{ with secret "kv/data/hosts/${host}/netbox-dns-sync" }}NETBOX_TOKEN={{ index .Data.data "netbox token" }}
        WEBHOOK_SECRET={{ .Data.data.password }}{{ end }}
        TECHNITIUM_TOKEN={{ with secret "kv/data/hosts/${host}/technitium-dns-sync" }}{{ .Data.data.token }}{{ end }}
      '';
      units = [ "dns-sync.service" ];
    };
  };
}
