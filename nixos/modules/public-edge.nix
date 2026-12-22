{
  config,
  lib,
  pkgs,
  ...
}:
let
  address = config.mySystem.wgHome.address;
  secrets = config.mySystem.openbaoAgent.secrets;
  # The cluster's keys in OpenBao name each host with underscores (public_edge_home_heartbeat_token).
  key = lib.replaceStrings [ "-" ] [ "_" ] config.networking.hostName;
  gatusPort = config.services.gatus.settings.web.port;

  # envoy-external's address at home. Its proxy listeners (8443, 8080, 8022) require PROXY v2 and accept it only from
  # this host's tunnel address (home-ops docs/network/public-edge.md, "Cluster").
  envoyExternal = "10.1.25.41";
  # Names Caddy answers itself instead of passing them home.
  localHosts = [ "status-${config.networking.hostName}.greyrock.io" ];
  tunnelPeers = config.networking.wireguard.interfaces.wg-home.peers;
in
{
  # The public edge for *.greyrock.io and *.cadshosting.com (public-edge): Caddy with the layer4 module takes public
  # TLS on 443, HTTP on 80 and SSH on 22 and passes each connection unchanged, with a PROXY v2 header, through the tunnel
  # to envoy-external, so Envoy and Forgejo see the real client address. It answers its own Gatus page itself. Written
  # from home-ops docker/public-edge/ (03-caddy-l4, 04-gatus) and ansible/public-edge/ (the tunnel's routes, the firewall,
  # sshd on 22222); CrowdSec is nixos/modules/crowdsec.nix, the country blocks nixos/modules/geo-block.nix, the tunnel
  # nixos/modules/wg-home.nix.
  options.mySystem.traits.publicEdge = lib.mkEnableOption "the public edge for *.greyrock.io and *.cadshosting.com";

  config = lib.mkIf config.mySystem.traits.publicEdge {
    assertions = [
      {
        assertion = config.mySystem.traits.wgHome && config.mySystem.traits.openbaoAgent;
        message = "mySystem.traits.publicEdge needs mySystem.traits.wgHome and mySystem.traits.openbaoAgent.";
      }
    ];

    # Through the tunnel: envoy-external, and kerfuffle, whose Prometheus scrapes the exporters (beside office-gw, the
    # NAS OpenBao and envoy-internal, which wg-home.nix adds).
    mySystem.wgHome.allowedIPs = [
      "${envoyExternal}/32"
      "10.1.20.10/32"
    ];

    # The Fedora tunnel has `Table = off` and a unit that adds one route per destination with the tunnel address as
    # source (ansible/public-edge/templates/public-edge-route.service). Here systemd-networkd adds the same routes,
    # `dev wg-home src 10.254.45.2`, instead of the plain routes wg-home.nix's allowed IPs would get.
    networking.wireguard.interfaces.wg-home.allowedIPsAsRoutes = false;
    systemd.network.networks."40-wg-home".routes = map (dst: {
      Destination = dst;
      PreferredSource = address;
      Scope = "link";
    }) (lib.unique (lib.concatMap (p: p.allowedIPs) tunnelPeers));

    mySystem.monitoring = {
      scrapers = [ "10.1.20.10" ];
      interface = "wg-home";
    };

    # As on Fedora (firewalld zone public: 22, 80, 443 and 22222; the tunnel in zone trusted): office-gw decides what
    # enters the tunnel, which is replies from envoy-external and Prometheus on kerfuffle. Host SSH is on 22222, because
    # 22 is Forgejo's SSH, passed home.
    networking.firewall = {
      allowedTCPPorts = [
        22
        80
        443
      ];
      trustedInterfaces = [ "wg-home" ];
    };
    services.openssh.ports = [ 22222 ];

    # docker/public-edge/03-caddy-l4/config/Caddyfile, unchanged but for the addresses: Caddy's own HTTP and HTTPS servers
    # listen on 127.0.0.1 (8080, 8443; in the container they were its own network) and Gatus is on 127.0.0.1:8081.
    # Only TLS crosses the tunnel on 443 and only SSH on 22: anything else is closed here. Its own names get a Google
    # Trust Services certificate over the TLS-ALPN challenge; the ACME account, its EAB key and the certificate are
    # carried over from the container's caddy-data volume to /var/lib/caddy/.local/share/caddy (caddy's home). HTTP on
    # 80 for its own names answers 400, as it does on Fedora (2026-12-22): Caddy's redirect server does not take the
    # PROXY header the layer4 route sends.
    services.caddy = {
      enable = true;
      package = pkgs.callPackage ../../pkgs/caddy-l4/package.nix { };
      environmentFile = secrets.caddy-env.path;
      acmeCA = "https://dv.acme-v02.api.pki.goog/directory";
      httpPort = 8080;
      httpsPort = 8443;
      logFormat = ''
        output stdout
        format json
      '';
      globalConfig = ''
        email {$CADDY_ACME_EMAIL}
        acme_eab {
          key_id {$GTS_EAB_KID}
          mac_key {$GTS_EAB_HMAC}
        }
        default_bind 127.0.0.1

        layer4 {
          :443 {
            matching_timeout 15s
            @local tls sni ${lib.concatStringsSep " " localHosts}
            route @local {
              proxy {
                proxy_protocol v2
                upstream 127.0.0.1:8443
              }
            }
            @tls tls
            route @tls {
              proxy {
                proxy_protocol v2
                upstream ${envoyExternal}:8443
              }
            }
          }
          :80 {
            @local_http http host ${lib.concatStringsSep " " localHosts}
            route @local_http {
              proxy {
                proxy_protocol v2
                upstream 127.0.0.1:8080
              }
            }
            route {
              proxy {
                proxy_protocol v2
                upstream ${envoyExternal}:8080
              }
            }
          }
          :22 {
            @ssh ssh
            route @ssh {
              proxy {
                proxy_protocol v2
                upstream ${envoyExternal}:8022
              }
            }
          }
        }

        servers 127.0.0.1:8443 {
          listener_wrappers {
            proxy_protocol {
              timeout 2s
              allow 127.0.0.1/32
            }
            tls
          }
        }
        servers 127.0.0.1:8080 {
          listener_wrappers {
            proxy_protocol {
              timeout 2s
              allow 127.0.0.1/32
            }
          }
        }
      '';
      extraConfig = ''
        status-${config.networking.hostName}.greyrock.io {
          tls {
            protocols tls1.3
            curves x25519mlkem768 x25519 secp256r1
          }
          reverse_proxy 127.0.0.1:${toString gatusPort}
        }
      '';
    };

    # docker/public-edge/04-gatus/config/config.yaml: home's status page from outside, the resolvers not answering DNS
    # on their public addresses, and Alertmanager's Watchdog heartbeat, with Pushover alerts. Its history
    # (/var/lib/private/gatus/gatus.db) is carried over.
    services.gatus = {
      enable = true;
      environmentFile = secrets.gatus-env.path;
      settings = {
        web = {
          address = "127.0.0.1";
          port = 8081;
        };
        storage = {
          type = "sqlite";
          caching = true;
          path = "/var/lib/gatus/gatus.db";
        };
        ui = {
          title = "Status | Gatus";
          header = "Status";
          logo = "https://avatars.githubusercontent.com/u/1583719";
          link = "https://github.com/doonga";
        };
        alerting.pushover = {
          application-token = "\${PUSHOVER_TOKEN}";
          user-key = "\${PUSHOVER_USER_KEY}";
          title = "Gatus";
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
        endpoints = [
          {
            name = "status page";
            group = "home";
            url = "https://status.greyrock.io";
            interval = "1m";
            ui = {
              hide-url = true;
              hide-hostname = true;
            };
            conditions = [ "[STATUS] == 200" ];
            alerts = [ { type = "pushover"; } ];
          }
        ]
        # A resolver must never answer DNS on its public address (open resolver). Healthy means no answer: a timeout or
        # REFUSED; NOERROR means it resolved for us.
        ++ lib.concatLists (
          lib.mapAttrsToList
            (name: ip: [
              {
                name = "${name} not an open resolver (udp)";
                group = "dns-upstream";
                url = ip;
                interval = "5m";
                dns = {
                  query-name = "cloudflare.com";
                  query-type = "A";
                };
                conditions = [ "[DNS_RCODE] != NOERROR" ];
                alerts = [ { type = "pushover"; } ];
              }
              {
                name = "${name} no public dns (tcp 53)";
                group = "dns-upstream";
                url = "tcp://${ip}:53";
                interval = "5m";
                conditions = [ "[CONNECTED] == false" ];
                alerts = [ { type = "pushover"; } ];
              }
              {
                name = "${name} no public dns-over-tls (tcp 853)";
                group = "dns-upstream";
                url = "tcp://${ip}:853";
                interval = "5m";
                conditions = [ "[CONNECTED] == false" ];
                alerts = [ { type = "pushover"; } ];
              }
            ])
            {
              resolver-01 = "192.210.150.84";
              resolver-02 = "64.188.8.13";
            }
        );
        # The cluster's Watchdog pushes about every 4 minutes to https://status-public-edge.greyrock.io.
        external-endpoints = [
          {
            name = "heartbeat";
            group = "home";
            token = "\${HEARTBEAT_TOKEN}";
            heartbeat.interval = "5m";
            alerts = [ { type = "pushover"; } ];
          }
        ];
      };
    };

    # What docker/public-edge/.doco-cd.yaml read, but Pushover's application token, which the Fedora host shares with
    # the resolvers and the cluster's gatus-cadshosting: this host has its own (kv/hosts/public-edge/pushover-gatus).
    # GATUS_REMOTE_DDNS_HOSTNAME (kv/hosts/public-edge/gatus) is not read: the Gatus configuration never used it. The
    # host's policy host-public-edge allows kv/hosts/public-edge/*; the shared paths are in its entry in home-ops
    # scripts/openbao/nixos_hosts.yaml.
    mySystem.openbaoAgent.secrets = {
      # Read by systemd (EnvironmentFile), so root-only. The e-mail address of Caddy's ACME account (also fluxer's) and
      # the Google Trust Services EAB key it registered with; the account itself is carried over.
      caddy-env = {
        template = ''
          CADDY_ACME_EMAIL={{ with secret "kv/data/shared/public-edge-acme" }}{{ .Data.data.username }}{{ end }}
          {{ with secret "kv/data/hosts/${config.networking.hostName}/google-trust-services-eab" }}GTS_EAB_KID={{ .Data.data.kid }}
          GTS_EAB_HMAC={{ .Data.data.hmac }}{{ end }}
        '';
        units = [ "caddy.service" ];
      };
      gatus-env = {
        template = ''
          HEARTBEAT_TOKEN={{ with secret "kv/data/cluster/gatus" }}{{ index .Data.data "${key}_home_heartbeat_token" }}{{ end }}
          PUSHOVER_TOKEN={{ with secret "kv/data/hosts/${config.networking.hostName}/pushover-gatus" }}{{ .Data.data.password }}{{ end }}
          PUSHOVER_USER_KEY={{ with secret "kv/data/cluster/pushover" }}{{ .Data.data.userkey_todd }}{{ end }}
        '';
        units = [ "gatus.service" ];
      };
    };
  };
}
