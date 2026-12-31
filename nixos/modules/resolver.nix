{ config, lib, ... }:
let
  addresses = import ../addresses.nix;
  cfg = config.mySystem.resolver;
  host = config.networking.hostName;
  address = config.mySystem.wgHome.address;
  gatusPort = config.services.gatus.settings.web.port;
in
{
  # An upstream DNS resolver for home (resolver-01, resolver-02), recursing from the root for dns-01 and dns-02, reached
  # over the VPS's tunnel only: Knot Resolver, with a Gatus behind Caddy on the tunnel address.
  # Written from home-ops ansible/dns-upstream/ and docker/<host>/ (both removed, #1867 and #1870; Knot replaces Technitium and Caddy Traefik); the tunnel
  # is nixos/modules/wg-home.nix, CrowdSec nixos/modules/crowdsec.nix, the country blocks nixos/modules/geo-block.nix.
  # dexd does not run here: docs/servers/README.md, "Decisions".
  options.mySystem.traits.resolver = lib.mkEnableOption "an upstream DNS resolver for home, over the VPS's tunnel";

  options.mySystem.resolver = {
    dnsClients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      # dns-01, dns-02 and k8s-01 (the blackbox probes; pods leave as the node's address).
      default = [
        addresses.dns-01.address
        addresses.dns-02.address
        addresses.k8s-01
      ];
      description = "Home addresses that may query the resolver (the resolver's own access list and the firewall).";
    };
    consoleSources = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        # Internal: browsers reaching the Gatus page.
        addresses.internalNetwork
        # k8s-01: Alertmanager's Watchdog heartbeat to Gatus.
        addresses.k8s-01
      ];
      description = "Home addresses that may reach Caddy (443) on the tunnel address.";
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

    # Prometheus scrapes over the tunnel from k8s-01, the only scraper in its allowed IPs.
    mySystem.monitoring = {
      scrapers = [ addresses.k8s-01 ];
      interface = "wg-home";
      # Knot's metrics, through Caddy (below).
      ports = [ 9153 ];
    };

    # The resolver and Caddy listen on the tunnel address only, which exists once systemd-networkd has set the tunnel
    # up; binding an address the host does not have yet lets them start in any order.
    boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;

    # On the public address only SSH is open (nixos/modules/ssh.nix). On the tunnel: DNS from the home resolvers,
    # Caddy from Internal and from Alertmanager; the exporters and comin from Prometheus (nixos/modules/monitoring.nix).
    # Nothing answers DNS on the public address even if the resolver's own bind or access list were wrong.
    networking.firewall.extraCommands = lib.concatStrings (
      lib.concatMap (src: [
        "iptables -A nixos-fw -i wg-home -s ${src} -p udp --dport 53 -j nixos-fw-accept\n"
        "iptables -A nixos-fw -i wg-home -s ${src} -p tcp --dport 53 -j nixos-fw-accept\n"
      ]) cfg.dnsClients
      ++ map (
        src: "iptables -A nixos-fw -i wg-home -s ${src} -p tcp --dport 443 -j nixos-fw-accept\n"
      ) cfg.consoleSources
    );

    # Gatus (https://status-<host>.greyrock.io) on the tunnel address (nixos/modules/internal-caddy.nix); port 80 is not
    # open, so nothing listens there. The name points at the tunnel address in dns-01's Technitium (mySystem.dnsRecords).
    mySystem.internalCaddy = {
      enable = true;
      inherit address;
      redirectHttp = false;
      sites."status-${host}".upstream = "127.0.0.1:${toString gatusPort}";
    };

    # Alertmanager's Watchdog heartbeat over the tunnel, and whether dns-01 and dns-02 resolve outside names, with
    # Pushover alerts (docker/<host>/04-gatus/config/config.yaml). This VPS resolves through Quad9, so it still alerts
    # when home DNS is down. Its history (/var/lib/private/gatus/gatus.db) is carried over.
    mySystem.homeGatus = {
      enable = true;
      title = "Gatus (${host})";
      heartbeatDescription = "no Watchdog heartbeat from home over ${host}'s tunnel";
    };
    services.gatus = {
      settings = {
        web.port = 8080;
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
              dns-01 = addresses.dns-01.address;
              dns-02 = addresses.dns-02.address;
            };
      };
    };

    mySystem.knot = {
      enable = true;
      settings = {
        # Both VPSs have 2 vCPUs.
        workers = 2;
        network = {
          # No global IPv6 address.
          do-ipv6 = false;
          listen = [
            {
              interface = address;
              port = 53;
              freebind = true;
            }
          ];
        };
        cache.size-max = "200M";
        views = [
          {
            subnets = [
              "0.0.0.0/0"
              "::/0"
            ];
            answer = "refused";
          }
          {
            subnets = cfg.dnsClients;
            answer = "allow";
          }
        ];
        # What home asks to see whether this resolver answers, without depending on anything outside.
        local-data.rules = [
          {
            name = "upstream-check.internal.greyrock.io";
            subtree = "redirect";
            address = "192.0.2.53";
            ttl = "5s";
          }
        ];
      };
    };

    # Only Knot's metrics leave the host, as http://<tunnel address>:9153/knot/metrics: the API that serves them can
    # also change the configuration. The site has no host name: Prometheus scrapes it by name, and Caddy would answer a
    # name it does not have with an empty 200.
    services.caddy.virtualHosts."http://:9153".extraConfig = ''
      bind ${address}
      handle /knot/metrics {
        rewrite * /metrics/prometheus
        reverse_proxy 127.0.0.1:8453
      }
      handle {
        abort
      }
    '';
  };
}
