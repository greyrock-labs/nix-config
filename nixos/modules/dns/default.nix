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
  # kea-sync writes Kea's whole configuration here; Kea reads it through /etc/kea/dhcp4-server.conf. Both run as Kea's
  # user and share its state directory (/var/lib/private/kea, DynamicUser), where the leases are too.
  keaConfig = "/var/lib/kea/kea-dhcp4.conf";
  keaSyncPort = 8090;
in
{
  # The dns role of dns-01 and dns-02, the two NUCs on the Servers VLAN (20): Technitium (the two-node cluster, dns-01
  # primary), Kea DHCPv4 in hot-standby (dns-01 primary) with kea-sync building its configuration from NetBox, and
  # Caddy in front of the Technitium console and the sync webhooks. Written from home-ops ansible/dns/ and
  # docker/dns-01, docker/dns-02 (01-traefik, 02-technitium, 05-kea; README in docker/dns-01; all removed in #1875 and
  # #1880, its README now home-ops docs/network/dns-dhcp.md; Caddy replaces Traefik,
  # docs/servers/README.md, "Decisions"). dns-01 adds dns-sync
  # (./dns-sync.nix); its netboot, backup and OpenBao unseal are separate traits. dexd does not run here: a converted
  # host's names come from a DNSEndpoint in home-ops (docs/servers/README.md, "Decisions").
  options.mySystem.traits.dns = lib.mkEnableOption "the dns role: Technitium, Kea DHCPv4 with kea-sync, and Caddy";

  options.mySystem.dns = {
    interface = lib.mkOption {
      type = lib.types.str;
      example = "enp85s0";
      description = "The wired interface that carries both addresses; Kea serves DHCP on it.";
    };
    address = lib.mkOption {
      type = lib.types.str;
      example = "10.1.20.25";
      description = "The host's first address: Technitium (DNS, console, cluster API), Caddy, and every connection the host makes.";
    };
    keaAddress = lib.mkOption {
      type = lib.types.str;
      example = "10.1.20.30";
      description = "The host's second address: Kea and kea-sync. The DHCP relays send here.";
    };
    peer = {
      address = lib.mkOption {
        type = lib.types.str;
        example = "10.1.20.23";
        description = "The other dns host's first address: its Technitium reaches the cluster API (53443) and its Kea's HA connections leave from it.";
      };
      keaAddress = lib.mkOption {
        type = lib.types.str;
        example = "10.1.20.29";
        description = "The other dns host's Kea address, also admitted to Kea's HA port (8005).";
      };
    };
    webhooks = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      internal = true;
      example = {
        kea-sync = "10.1.20.30:8090";
      };
      description = "Sync services Caddy serves at https://<host>-<name>.greyrock.io/hook only: name to upstream address and port.";
    };
  };

  config = lib.mkIf config.mySystem.traits.dns {
    assertions = [
      {
        assertion = config.mySystem.traits.openbaoAgent;
        message = "mySystem.traits.dns needs mySystem.traits.openbaoAgent (Caddy's and kea-sync's secrets).";
      }
    ];

    # DNS and DHCP to everyone, Caddy's 80 and 443 to everyone (Docker published Traefik's on Fedora), Technitium's
    # cluster API only to the other node, and Kea's HA port to both of the other node's addresses (its connections come
    # from its first address). Technitium's console (5380) and kea-sync (8090) stay closed: Caddy on this host reaches
    # them. As home-ops ansible/dns/playbook.yaml set firewalld (tag `firewall`).
    networking.firewall = {
      allowedTCPPorts = [
        53
        80
        443
      ];
      allowedUDPPorts = [
        53
        67
      ];
      extraCommands = ''
        iptables -A nixos-fw -p tcp -s ${cfg.peer.address} --dport 53443 -j nixos-fw-accept
        iptables -A nixos-fw -p tcp -s ${cfg.peer.address} --dport 8005 -j nixos-fw-accept
        iptables -A nixos-fw -p tcp -s ${cfg.peer.keaAddress} --dport 8005 -j nixos-fw-accept
      '';
    };

    # Technitium; its state (/var/lib/private/technitium-dns-server: settings, users and tokens, the cluster
    # configuration and its self-signed certificate, zones, apps with the query logs) is carried over from the Fedora
    # host's `technitium_config` volume. Its own settings bind DNS and the console to the first address only and send
    # zone transfers from it (home-ops docs/network/dns-dhcp.md, "After Technitium first starts"); the cluster copies the rest
    # from dns-01. The address must exist before it starts.
    services.technitium-dns-server.enable = true;
    systemd.services.technitium-dns-server = {
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
    };

    # Kea DHCPv4 from nixpkgs' stable series, bound to the Kea address only. kea-sync writes its configuration
    # (./kea-base.json: the subnets, the MSFT and HTTPClient classes, the hot-standby peers and the lease_cmds and ha
    # hooks; plus this host's interface, its HA name and NetBox's reservations). The leases persist in
    # /var/lib/kea/kea-leases4.csv (memfile), carried over from the Fedora host's `kea_leases` volume. The control
    # socket is /run/kea/kea4-ctrl-socket.
    services.kea.dhcp4 = {
      enable = true;
      configFile = keaConfig;
    };
    # Started after kea-sync has written a configuration, but not tied to it: a kea-sync restart (a new secret) must
    # not restart Kea, which puts HA back to waiting.
    systemd.services.kea-dhcp4-server = {
      wants = [ "kea-sync.service" ];
      after = [ "kea-sync.service" ];
    };

    # docker/dns-0x/05-kea/kea-sync.py, unchanged but its docstring: syncs at start, every 15 minutes, and on NetBox's
    # signed webhook (https://<host>-kea-sync.greyrock.io/hook, through Caddy); tests a changed configuration with
    # Kea's config-test, then reloads Kea. It runs as Kea's user so it can write the configuration and use the control
    # socket; systemd shares the state and runtime directories between the two units.
    systemd.services.kea-sync = {
      description = "Kea configuration from NetBox (kea-sync)";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      environment = {
        KEA_BASE = "${./kea-base.json}";
        KEA_CONFIG = keaConfig;
        KEA_SOCKET = "/run/kea/kea4-ctrl-socket";
        KEA_INTERFACE = "${cfg.interface}/${cfg.keaAddress}";
        KEA_SERVER_NAME = host;
        LISTEN = "${cfg.keaAddress}:${toString keaSyncPort}";
        PYTHONDONTWRITEBYTECODE = "1";
      };
      serviceConfig = {
        ExecStart = "${pkgs.python3}/bin/python3 ${./kea-sync.py}";
        # Started once a configuration exists, so Kea, ordered after this unit, has one to read. The first one needs
        # NetBox; the carried-over one counts.
        ExecStartPost = "${pkgs.bash}/bin/bash -c 'until [ -s ${keaConfig} ]; do sleep 2; done'";
        TimeoutStartSec = "10min";
        EnvironmentFile = secrets.kea-sync-env.path;
        DynamicUser = true;
        User = "kea";
        Group = "kea";
        StateDirectory = "kea";
        RuntimeDirectory = "kea";
        RuntimeDirectoryMode = "0750";
        RuntimeDirectoryPreserve = true;
        UMask = "0077";
        Restart = "always";
        RestartSec = 15;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };

    # The Technitium console (https://<host>.greyrock.io) and the sync webhooks (https://<host>-<name>.greyrock.io/hook,
    # mySystem.dns.webhooks) behind Caddy on the first address, with a *.greyrock.io certificate from Google Trust
    # Services (DNS challenge at Cloudflare, through the plugin in pkgs/caddy-cloudflare), as nixos/modules/resolver.nix
    # has it. TLS 1.3 only, hybrid post-quantum key exchange first, as Traefik had it on Fedora; HTTP/1.1 and HTTP/2
    # only (UDP 443 is not open); HTTP on port 80 redirected to HTTPS; any other name or path aborted. The names point
    # at the first address in dns-01's Technitium (home-ops DNSEndpoint `dns-hosts`). Caddy keeps its ACME account and
    # certificate in /var/lib/caddy.
    services.caddy = {
      enable = true;
      package = pkgs.callPackage ../../../pkgs/caddy-cloudflare/package.nix { };
      environmentFile = secrets.caddy-env.path;
      email = "acme@greyrock.io";
      acmeCA = "https://dv.acme-v02.api.pki.goog/directory";
      # The EAB key binds to the first ACME account registered with it, so Caddy has its own (secret caddy-env).
      globalConfig = ''
        acme_eab {
          key_id {$GTS_EAB_KID}
          mac_key {$GTS_EAB_HMAC}
        }
        key_type p384
        default_bind ${cfg.address}
        servers {
          protocols h1 h2
        }
      '';
      extraConfig = ''
        *.greyrock.io {
          tls {
            dns cloudflare {$CF_DNS_API_TOKEN}
            resolvers 1.1.1.1 8.8.8.8
            protocols tls1.3
            curves x25519mlkem768 x25519 secp256r1
          }

          @technitium host ${host}.greyrock.io
          handle @technitium {
            reverse_proxy ${cfg.address}:5380
          }
        ${lib.concatStrings (
          lib.mapAttrsToList (
            name: upstream:
            let
              matcher = lib.replaceStrings [ "-" ] [ "_" ] name;
            in
            ''

              @${matcher} {
                host ${host}-${name}.greyrock.io
                path /hook
              }
              handle @${matcher} {
                reverse_proxy ${upstream}
              }
            ''
          ) cfg.webhooks
        )}
          handle {
            abort
          }
        }
      '';
    };
    mySystem.dns.webhooks.kea-sync = "${cfg.keaAddress}:${toString keaSyncPort}";

    # kea-sync's path and key as home-ops' docker/<host>/.doco-cd.yaml read them, plus Caddy's own two under
    # kv/hosts/<host>/ (the Fedora Traefik's token and EAB key were its alone); the host's policy host-<host> allows
    # kv/hosts/<host>/*. kv/shared/technitium (the admin password) is not read: Technitium used it only at its
    # first start, and the admin login is in the carried-over state.
    mySystem.openbaoAgent.secrets = {
      # Read by systemd (EnvironmentFile), so root-only. Caddy's own Cloudflare token (Zone DNS edit on greyrock.io)
      # and a Google Trust Services EAB key that no other ACME account has used.
      caddy-env = {
        template = ''
          CF_DNS_API_TOKEN={{ with secret "kv/data/hosts/${host}/cloudflare-caddy" }}{{ .Data.data.password }}{{ end }}
          {{ with secret "kv/data/hosts/${host}/google-trust-services-eab-caddy" }}GTS_EAB_KID={{ .Data.data.kid }}
          GTS_EAB_HMAC={{ .Data.data.hmac }}{{ end }}
        '';
        units = [ "caddy.service" ];
      };
      # kea-sync's read-only NetBox token (`kea-sync <host>` in NetBox) and the secret NetBox signs its webhook with.
      kea-sync-env = {
        template = ''
          {{ with secret "kv/data/hosts/${host}/kea-sync" }}NETBOX_TOKEN={{ .Data.data.netbox_token }}
          WEBHOOK_SECRET={{ .Data.data.webhook_secret }}{{ end }}
        '';
        units = [ "kea-sync.service" ];
      };
    };
  };
}
