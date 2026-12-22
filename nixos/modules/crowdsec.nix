{ config, lib, ... }:
let
  cfg = config.mySystem.crowdsec;
  secrets = config.mySystem.openbaoAgent.secrets;
  # The cluster's keys in kv/cluster/crowdsec name each host with underscores (resolver_02_machine_password).
  key = lib.replaceStrings [ "-" ] [ "_" ] config.networking.hostName;
in
{
  # A CrowdSec agent and firewall bouncer that report to the cluster's local API (LAPI), as home-ops ran them in
  # containers on the VPSs (docker/<host>/01-crowdsec and 06-crowdsec-bouncer). The agent has no local API of its own:
  # its alerts go to the cluster, which holds every decision, and the bouncer drops the addresses the cluster bans. The
  # machine and the bouncer key are registered on the LAPI already (home-ops kubernetes/apps/crowdsec); their
  # credentials come from OpenBao, so no state carries over: the hub and the GeoIP data download again.
  options.mySystem.traits.crowdsec = lib.mkEnableOption "a CrowdSec agent and firewall bouncer reporting to the cluster LAPI";

  options.mySystem.crowdsec = {
    lapiUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://crowdsec-lapi.greyrock.io/";
      description = "The cluster's CrowdSec local API.";
    };
    machinePasswordKey = lib.mkOption {
      type = lib.types.str;
      default = "${key}_machine_password";
      defaultText = lib.literalExpression ''"<host, with underscores>_machine_password"'';
      description = "Key in OpenBao kv/cluster/crowdsec with the password of this host's machine on the LAPI.";
    };
    bouncerKeyKey = lib.mkOption {
      type = lib.types.str;
      default = "bouncer_key_${key}";
      defaultText = lib.literalExpression ''"bouncer_key_<host, with underscores>"'';
      description = "Key in OpenBao kv/cluster/crowdsec with this host's bouncer API key.";
    };
  };

  config = lib.mkIf config.mySystem.traits.crowdsec {
    assertions = [
      {
        assertion = config.mySystem.traits.openbaoAgent;
        message = "mySystem.traits.crowdsec reads its credentials from OpenBao: set mySystem.traits.openbaoAgent.";
      }
    ];

    services.crowdsec = {
      enable = true;
      # The container's COLLECTIONS and PARSERS.
      hub = {
        collections = [
          "crowdsecurity/linux"
          "crowdsecurity/sshd"
          "crowdsecurity/iptables"
        ];
        parsers = [ "crowdsecurity/geoip-enrich" ];
      };
      settings = {
        # The machine registered on the LAPI is named after the host (the container's AGENT_USERNAME), which is the
        # module's default name.
        config.api = {
          server.enable = false;
          client.credentials_path = secrets.crowdsec-lapi.path;
        };
        # The module's default acquisition reads sshd from the journal, as docker/<host>/01-crowdsec/acquis.d did.
        scenarios = [
          {
            type = "trigger";
            name = "custom/gafam-asn";
            description = "Ban traffic from GAFAM (Google, Apple, Facebook/Meta, Amazon, Microsoft) AS numbers";
            filter = ''
              evt.Meta.ASNumber in [
                "15169", "396982",
                "714", "6185",
                "32934", "63293",
                "16509", "14618",
                "8075", "8068", "3598"
              ]'';
            groupby = "evt.Meta.source_ip";
            blackhole = "5m";
            labels = {
              remediation = true;
              type = "ban";
            };
          }
        ];
        postOverflows.s01Whitelist = [
          {
            name = "greyrock/home-wan";
            description = "Never ban the home WAN address";
            whitelist = {
              reason = "home WAN";
              expression = [ ''evt.Overflow.Alert.Source.IP in LookupHost("home-wan.greyrock.io")'' ];
            };
          }
        ];
      };
    };

    services.crowdsec-firewall-bouncer = {
      enable = true;
      # The key is the one registered on the cluster's LAPI, not one made by a local CrowdSec.
      registerBouncer.enable = false;
      secrets.apiKeyPath = secrets.crowdsec-bouncer.path;
      # docker/<host>/06-crowdsec-bouncer/config/crowdsec-firewall-bouncer.yaml, without the DOCKER-USER chain.
      settings = {
        mode = "iptables";
        api_url = cfg.lapiUrl;
        # Keep retrying, rather than exit and flush the ban rules, while the LAPI cannot be reached at start.
        retry_initial_connect = true;
        disable_ipv6 = false;
        deny_action = "DROP";
        deny_log = false;
        supported_decisions_types = [ "ban" ];
        iptables_chains = [
          "INPUT"
          "FORWARD"
        ];
      };
    };

    mySystem.openbaoAgent.secrets = {
      crowdsec-lapi = {
        template = ''
          url: ${cfg.lapiUrl}
          login: ${config.services.crowdsec.name}
          password: {{ with secret "kv/data/cluster/crowdsec" }}{{ index .Data.data "${cfg.machinePasswordKey}" }}{{ end }}
        '';
        # The agent runs as `crowdsec`, a static user the nixpkgs module makes (in `systemd-journal`, for the journal).
        owner = config.services.crowdsec.user;
        group = config.services.crowdsec.group;
        units = [ "crowdsec.service" ];
      };
      # Read by systemd (LoadCredential), so root-only.
      crowdsec-bouncer = {
        template = ''{{ with secret "kv/data/cluster/crowdsec" }}{{ index .Data.data "${cfg.bouncerKeyKey}" }}{{ end }}'';
        units = [ "crowdsec-firewall-bouncer.service" ];
      };
    };
  };
}
