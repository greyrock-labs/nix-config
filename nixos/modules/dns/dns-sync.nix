{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.dns;
  host = config.networking.hostName;
  secrets = config.mySystem.secrets;
  port = 8091;
in
{
  # dns-sync on the Technitium cluster primary (dns-01 only; dns-02 gets the records by zone transfer): every NetBox IP
  # address with a dns_name in internal.greyrock.io becomes an A or AAAA record and a PTR. home-ops
  # docker/dns-01/02-technitium/dns-sync.py; README "DNS from NetBox". Syncs at start, every 15 minutes and on
  # NetBox's signed webhook at https://<host>-dns-sync.greyrock.io/hook, through Caddy (mySystem.internalCaddy).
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

    mySystem.internalCaddy.sites."${host}-dns-sync" = {
      upstream = "${cfg.address}:${toString port}";
      path = "/hook";
    };

    # Its own read-only NetBox token and webhook secret, and the API token of the Technitium user dns-sync (Modify on
    # internal.greyrock.io and the reverse zones only).
    mySystem.secrets.dns-sync-env = {
      values = {
        netbox = {
          path = "hosts/${host}/netbox-dns-sync";
          key = "netbox token";
        };
        webhook = {
          path = "hosts/${host}/netbox-dns-sync";
          key = "password";
        };
        technitium = {
          path = "hosts/${host}/technitium-dns-sync";
          key = "token";
        };
      };
      content = v: ''
        NETBOX_TOKEN=${v.netbox}
        WEBHOOK_SECRET=${v.webhook}
        TECHNITIUM_TOKEN=${v.technitium}
      '';
      units = [ "dns-sync.service" ];
    };
  };
}
