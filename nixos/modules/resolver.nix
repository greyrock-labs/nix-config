{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.resolver;
  host = config.networking.hostName;
  # The cluster's keys in OpenBao name each host with underscores (resolver_02_home_heartbeat_token).
  key = lib.replaceStrings [ "-" ] [ "_" ] host;
  address = config.mySystem.wgHome.address;
  secrets = config.mySystem.openbaoAgent.secrets;
  gatusPort = config.services.gatus.settings.web.port;
  technitiumApi = "http://127.0.0.1:5380/api";

  # Settings Technitium keeps in its own state (dns.config) and has no NixOS option for, as home-ops' playbook applied
  # them through the API (ansible/dns-upstream/playbook.yaml, tag `technitium`).
  technitiumSettings = {
    # The default 10,000 fills up: the resolvers cache every zone's NS, DS and DNSKEY records too.
    cacheMaximumEntries = "100000";
    dnsServerDomain = "${host}.vps.greyrock.io";
    dnsServerLocalEndPoints = "${address}:53";
    webServiceLocalAddresses = "127.0.0.1";
    recursion = "UseSpecifiedNetworkACL";
    recursionNetworkACL = lib.concatStringsSep "," cfg.dnsClients;
    dnssecValidation = "true";
    qnameMinimization = "true";
    eDnsClientSubnet = "false";
    logQueries = "false";
    enableBlocking = "false";
    enableDnsOverHttps = "false";
    enableDnsOverTls = "false";
    enableDnsOverQuic = "false";
    forwarders = "false";
  };
in
{
  # An upstream DNS resolver for home (resolver-01, resolver-02): Technitium recursing from the root for dns-01 and
  # dns-02, reached over the VPS's tunnel only, with its console and a Gatus behind Traefik on the tunnel address.
  # Written from home-ops ansible/dns-upstream/ and docker/<host>/ (02-technitium, 03-traefik, 04-gatus); the tunnel
  # is nixos/modules/wg-home.nix, CrowdSec nixos/modules/crowdsec.nix, the country blocks nixos/modules/geo-block.nix.
  # dexd does not run here: docs/servers/README.md, "Decisions".
  options.mySystem.traits.resolver = lib.mkEnableOption "an upstream DNS resolver for home, over the VPS's tunnel";

  options.mySystem.resolver = {
    dnsClients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      # dns-01, dns-02 and kerfuffle (the blackbox probes; pods leave as the node's address).
      default = [
        "10.1.20.23"
        "10.1.20.25"
        "10.1.20.10"
      ];
      description = "Home addresses that may query the resolver (Technitium's recursion ACL and the firewall).";
    };
    consoleSources = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        # Internal: browsers reaching the Technitium console and the Gatus page.
        "10.1.10.0/24"
        # kerfuffle: Alertmanager's Watchdog heartbeat to Gatus.
        "10.1.20.10"
      ];
      description = "Home addresses that may reach Traefik (443) on the tunnel address.";
    };
  };

  config = lib.mkIf config.mySystem.traits.resolver {
    assertions = [
      {
        assertion = config.mySystem.traits.wgHome && config.mySystem.traits.openbaoAgent;
        message = "mySystem.traits.resolver needs mySystem.traits.wgHome and mySystem.traits.openbaoAgent.";
      }
    ];

    mySystem.wgHome.allowedIPs = map (a: if lib.hasInfix "/" a then a else "${a}/32") (
      cfg.dnsClients ++ cfg.consoleSources
    );

    # Prometheus scrapes over the tunnel from kerfuffle, the only scraper in its allowed IPs.
    mySystem.monitoring = {
      scrapers = [ "10.1.20.10" ];
      interface = "wg-home";
    };

    # Technitium and Traefik listen on the tunnel address only, which exists once systemd-networkd has set the tunnel
    # up; binding an address the host does not have yet lets them start in any order.
    boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;

    # On the public address only SSH is open (nixos/modules/ssh.nix). On the tunnel: DNS from the home resolvers,
    # Traefik from Internal and from Alertmanager; the exporters and comin from Prometheus (nixos/modules/monitoring.nix).
    # Nothing answers DNS on the public address even if Technitium's own bind or ACL were wrong.
    networking.firewall.extraCommands = lib.concatStrings (
      lib.concatMap (src: [
        "iptables -A nixos-fw -i wg-home -s ${src} -p udp --dport 53 -j nixos-fw-accept\n"
        "iptables -A nixos-fw -i wg-home -s ${src} -p tcp --dport 53 -j nixos-fw-accept\n"
      ]) cfg.dnsClients
      ++ map (
        src: "iptables -A nixos-fw -i wg-home -s ${src} -p tcp --dport 443 -j nixos-fw-accept\n"
      ) cfg.consoleSources
    );

    # Recursive resolver; its state (/var/lib/private/technitium-dns-server: settings, the admin login, the cache) is
    # carried over from the Fedora host's `technitium_config` volume. The console listens on 127.0.0.1:5380, behind
    # Traefik.
    services.technitium-dns-server.enable = true;

    # Applies technitiumSettings after every start of Technitium and whenever the admin password changes, so the
    # settings stay as declared here even if the carried-over state differs.
    systemd.services.technitium-settings = {
      description = "Apply Technitium's settings through its API";
      wantedBy = [ "multi-user.target" ];
      requires = [ "technitium-dns-server.service" ];
      after = [ "technitium-dns-server.service" ];
      partOf = [ "technitium-dns-server.service" ];
      path = [
        pkgs.curl
        pkgs.jq
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        RuntimeDirectory = "technitium-settings";
        RuntimeDirectoryMode = "0700";
        UMask = "0077";
      };
      # The session token goes through a file, never the command line.
      script = ''
        tok=$RUNTIME_DIRECTORY/token
        for _ in $(seq 60); do
          if curl -sf --data-urlencode user=admin --data-urlencode pass@${secrets.technitium-admin.path} \
            ${technitiumApi}/user/login | jq -ej 'select(.status == "ok") | .token' > "$tok"; then
            break
          fi
          sleep 5
        done
        if [ ! -s "$tok" ]; then
          echo "Technitium refused the admin login or did not answer" >&2
          exit 1
        fi
        curl -sf --data-urlencode "token@$tok" ${
          lib.concatStringsSep " " (
            lib.mapAttrsToList (n: v: "--data-urlencode ${lib.escapeShellArg "${n}=${v}"}") technitiumSettings
          )
        } ${technitiumApi}/settings/set | jq -e '.status == "ok"' > /dev/null
        curl -sf --data-urlencode "token@$tok" ${technitiumApi}/user/logout > /dev/null || true
        echo "Technitium settings applied"
      '';
    };

    # The console (https://<host>.greyrock.io) and Gatus (https://status-<host>.greyrock.io) on the tunnel address,
    # with a *.greyrock.io certificate from Google Trust Services (DNS challenge at Cloudflare). The ACME account and
    # certificate (acme.json) are carried over, so no new EAB key is needed. Both names point at the tunnel address in
    # dns-01's Technitium.
    services.traefik = {
      enable = true;
      environmentFiles = [ secrets.traefik-env.path ];
      staticConfigOptions = {
        entryPoints.websecure = {
          address = "${address}:443";
          http.tls = {
            certResolver = "gts";
            domains = [ { main = "*.greyrock.io"; } ];
            options = "pq-tls13@file";
          };
        };
        certificatesResolvers.gts.acme = {
          caServer = "https://dv.acme-v02.api.pki.goog/directory";
          email = "acme@greyrock.io";
          keyType = "EC384";
          storage = "${config.services.traefik.dataDir}/acme.json";
          dnsChallenge = {
            provider = "cloudflare";
            resolvers = [
              "1.1.1.1:53"
              "8.8.8.8:53"
            ];
          };
          # Filled in from the environment file by envsubst before Traefik starts.
          eab = {
            kid = "\${GTS_EAB_KID}";
            hmacEncoded = "\${GTS_EAB_HMAC}";
          };
        };
      };
      dynamicConfigOptions = {
        http = {
          routers = {
            technitium = {
              rule = "Host(`${host}.greyrock.io`)";
              entryPoints = [ "websecure" ];
              service = "technitium";
            };
            gatus = {
              rule = "Host(`status-${host}.greyrock.io`)";
              entryPoints = [ "websecure" ];
              service = "gatus";
            };
          };
          services = {
            technitium.loadBalancer.servers = [ { url = "http://127.0.0.1:5380"; } ];
            gatus.loadBalancer.servers = [ { url = "http://127.0.0.1:${toString gatusPort}"; } ];
          };
        };
        # TLS 1.3 only, hybrid post-quantum key exchange first.
        tls.options.pq-tls13 = {
          minVersion = "VersionTLS13";
          curvePreferences = [
            "X25519MLKEM768"
            "X25519"
            "CurveP256"
          ];
        };
      };
    };
    # The carried-over acme.json arrives owned by root; Traefik needs it as its own, mode 0600.
    systemd.tmpfiles.rules = [
      "z ${config.services.traefik.dataDir}/acme.json 0600 traefik traefik -"
    ];

    # Alertmanager's Watchdog heartbeat over the tunnel, and whether dns-01 and dns-02 resolve outside names, with
    # Pushover alerts (docker/<host>/04-gatus/config/config.yaml). This VPS resolves through Quad9, so it still alerts
    # when home DNS is down. Its history (/var/lib/private/gatus/gatus.db) is carried over.
    services.gatus = {
      enable = true;
      environmentFile = secrets.gatus-env.path;
      settings = {
        web = {
          address = "127.0.0.1";
          port = 8080;
        };
        storage = {
          type = "sqlite";
          path = "/var/lib/gatus/gatus.db";
        };
        alerting.pushover = {
          application-token = "\${PUSHOVER_TOKEN}";
          user-key = "\${PUSHOVER_USER_KEY}";
          title = "Gatus (${host})";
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
        # The public-name checks cover what the heartbeat cannot: home DNS answering its own names but no outside
        # ones, so Alertmanager cannot resolve Pushover.
        endpoints =
          lib.mapAttrsToList
            (name: addr: {
              name = "${name} | public name";
              group = "home-dns";
              url = addr;
              interval = "1m";
              dns = {
                query-name = "cloudflare.com";
                query-type = "A";
              };
              conditions = [ "[DNS_RCODE] == NOERROR" ];
              alerts = [ { type = "pushover"; } ];
            })
            {
              dns-01 = "10.1.20.23";
              dns-02 = "10.1.20.25";
            };
        # The cluster's Watchdog pushes about every 4 minutes, so this fails when the tunnel, home's internet, the
        # cluster or Alertmanager stops.
        external-endpoints = [
          {
            name = "heartbeat";
            group = "home";
            token = "\${HEARTBEAT_TOKEN}";
            heartbeat.interval = "5m";
            alerts = [
              {
                type = "pushover";
                description = "no Watchdog heartbeat from home over ${host}'s tunnel";
              }
            ];
          }
        ];
      };
    };

    # The paths and keys home-ops' docker/<host>/.doco-cd.yaml read; the host's policy host-<host> allows them.
    mySystem.openbaoAgent.secrets = {
      technitium-admin = {
        template = ''{{ with secret "kv/data/hosts/${host}/technitium" }}{{ .Data.data.password }}{{ end }}'';
        units = [ "technitium-settings.service" ];
      };
      # Read by systemd (EnvironmentFile), so root-only.
      traefik-env = {
        template = ''
          CF_DNS_API_TOKEN={{ with secret "kv/data/hosts/${host}/cloudflare-traefik" }}{{ .Data.data.password }}{{ end }}
          {{ with secret "kv/data/hosts/${host}/google-trust-services-eab" }}GTS_EAB_KID={{ .Data.data.kid }}
          GTS_EAB_HMAC={{ .Data.data.hmac }}{{ end }}
        '';
        units = [ "traefik.service" ];
      };
      gatus-env = {
        template = ''
          HEARTBEAT_TOKEN={{ with secret "kv/data/cluster/gatus" }}{{ index .Data.data "${key}_home_heartbeat_token" }}{{ end }}
          PUSHOVER_TOKEN={{ with secret "kv/data/cluster/pushover-gatus" }}{{ .Data.data.password }}{{ end }}
          PUSHOVER_USER_KEY={{ with secret "kv/data/cluster/pushover" }}{{ .Data.data.userkey_todd }}{{ end }}
        '';
        units = [ "gatus.service" ];
      };
    };
  };
}
