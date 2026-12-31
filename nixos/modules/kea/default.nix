{
  config,
  lib,
  pkgs,
  ...
}:
let
  addresses = import ../../addresses.nix;
  cfg = config.mySystem.kea;
  host = config.networking.hostName;
  secrets = config.mySystem.openbaoAgent.secrets;
  # kea-sync writes Kea's whole configuration here; Kea reads it through /etc/kea/dhcp4-server.conf. Both run as Kea's
  # user and share its state directory (/var/lib/private/kea, DynamicUser), where the leases are too.
  keaConfig = "/var/lib/kea/kea-dhcp4.conf";
  keaSyncPort = 8090;
  # The two places of the pair, with their addresses.
  peers = lib.concatMap (
    hook: lib.concatMap (ha: ha.peers) (hook.parameters.high-availability or [ ])
  ) (lib.importJSON ./kea-base.json).Dhcp4.hooks-libraries;
  # With `ddns`, Kea registers a name for each lease. Until a host sets it, Kea's configuration stays as it is.
  keaBase =
    if cfg.ddns then
      pkgs.writeText "kea-base.json" (
        builtins.toJSON (import ./ddns.nix { inherit lib; } (lib.importJSON ./kea-base.json))
      )
    else
      ./kea-base.json;
  waitForConfigAndAddress = pkgs.writeShellApplication {
    name = "kea-wait-for-config-and-address";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.iproute2
    ];
    text = builtins.readFile ./wait-for-config-and-address.sh;
  };
in
{
  # One server of the DHCP pair: Kea DHCPv4 in hot-standby, and kea-sync, which builds its configuration from NetBox.
  # Kea starts from what is on its own disk, so DHCP comes back after a power cut with OpenBao, NetBox and DNS away.
  options.mySystem.traits.kea = lib.mkEnableOption "one server of the DHCP pair: Kea DHCPv4 with kea-sync";

  options.mySystem.kea = {
    interface = lib.mkOption {
      type = lib.types.str;
      example = "enp85s0";
      description = "The wired interface that carries both addresses; Kea serves DHCP on it.";
    };
    address = lib.mkOption {
      type = lib.types.str;
      example = "10.1.20.25";
      description = "The host's own address, from which its connections leave, also those to the other Kea.";
    };
    syncListen = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = ''
        Where kea-sync takes NetBox's signed webhook, on port ${toString keaSyncPort}: on loopback behind the host's Caddy, or
        on the host's own address. Never the Kea address, which can be absent (`active`).
      '';
    };
    keaAddress = lib.mkOption {
      type = lib.types.str;
      example = "10.1.20.30";
      description = "The address of this server's place in the pair, a second one on the interface. The DHCP relays send here.";
    };
    serverName = lib.mkOption {
      type = lib.types.enum [
        "dns-01"
        "dns-02"
      ];
      description = ''
        This server's place in the pair, as `kea-base.json` names it: `dns-01` is the primary at 10.1.20.29, `dns-02` the
        standby at 10.1.20.30, whichever machine has the address. The names stay for good: Kea refuses a heartbeat from a
        name it does not know, and the two hosts deploy at different times, so after a renaming each would take the other
        for dead.
      '';
    };
    active = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether this host has the Kea address and runs Kea. Without it kea-sync still keeps the configuration on disk
        current, so that Kea can start at once when the address comes here.
      '';
    };
    ddns = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether Kea registers its clients' names in BIND on dhcp-01 (`mySystem.bind`), with this host's own TSIG key.
        Reserved devices then keep their lease for 7 days.
      '';
    };
    hostnames = lib.mkOption {
      type = lib.types.str;
      default = "all";
      example = "k8s-03,office-tv";
      description = "With `ddns`: which reserved devices get their NetBox name, `all` or a list of short names with commas.";
    };
    haSources = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = lib.unique (
        lib.concatMap
          (h: [
            addresses.${h}.address
            addresses.${h}.kea
          ])
          [
            "dns-01"
            "dns-02"
            "dhcp-01"
            "dhcp-02"
          ]
      );
      defaultText = lib.literalMD "both addresses of every host in `nixos/addresses.nix` that can be a server of the pair";
      description = "Who may reach Kea's failover port, 8005. A server's connections leave from its own address.";
    };
  };

  config = lib.mkIf config.mySystem.traits.kea (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = lib.any (p: p.name == cfg.serverName && lib.hasInfix "/${cfg.keaAddress}:" p.url) peers;
            message = "mySystem.kea.keaAddress is not the address that kea-base.json gives ${cfg.serverName} (mySystem.kea.serverName).";
          }
          {
            assertion = config.mySystem.traits.openbaoAgent;
            message = "mySystem.traits.kea needs mySystem.traits.openbaoAgent (kea-sync's secrets).";
          }
          {
            assertion = cfg.syncListen != cfg.keaAddress;
            message = "mySystem.kea.syncListen must not be the Kea address: it is absent while mySystem.kea.active is false.";
          }
        ];

        # kea-sync: syncs at start, every 15 minutes, and on NetBox's signed webhook (POST /hook); sends a changed
        # configuration to Kea (config-test, then config-set), writes it once Kea has taken it, and retries when that
        # fails. While Kea is not running it only writes. It runs as Kea's user so it can write the configuration and use
        # the control socket; systemd shares the state and runtime directories between the two units.
        systemd.services.kea-sync = {
          description = "Kea configuration from NetBox (kea-sync)";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          environment = {
            KEA_BASE = "${keaBase}";
            KEA_CONFIG = keaConfig;
            KEA_SOCKET = "/run/kea/kea4-ctrl-socket";
            KEA_INTERFACE = "${cfg.interface}/${cfg.keaAddress}";
            KEA_SERVER_NAME = cfg.serverName;
            LISTEN = "${cfg.syncListen}:${toString keaSyncPort}";
            PYTHONDONTWRITEBYTECODE = "1";
          }
          // lib.optionalAttrs cfg.ddns { KEA_HOSTNAMES = cfg.hostnames; };
          serviceConfig = {
            ExecStart = "${pkgs.python3}/bin/python3 ${./kea-sync.py}";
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

        # https://<host>-kea-sync.greyrock.io/hook, on a host that has a Caddy (nixos/modules/internal-caddy.nix).
        mySystem.internalCaddy.sites."${host}-kea-sync" = {
          upstream = "${cfg.syncListen}:${toString keaSyncPort}";
          path = "/hook";
        };

        # kea-sync's read-only NetBox token (`kea-sync <host>` in NetBox) and the secret NetBox signs its webhook with. The
        # host's policy host-<host> allows kv/hosts/<host>/*.
        mySystem.openbaoAgent = {
          # OpenBao is on the NAS, which can come up long after this host: kea-sync waits for its secrets without a limit.
          waitForServer = true;
          secrets.kea-sync-env = {
            template = ''
              {{ with secret "kv/data/hosts/${host}/kea-sync" }}NETBOX_TOKEN={{ .Data.data.netbox_token }}
              WEBHOOK_SECRET={{ .Data.data.webhook_secret }}{{ end }}
            '';
            units = [ "kea-sync.service" ];
          };
        };
        # This name is in a zone the house's own DNS serves, which may not be up when the agent logs in.
        networking.hosts.${addresses.nasServices} = [ "bao.greyrock.io" ];
      }

      (lib.mkIf cfg.active {
        mySystem.network.static.extraAddresses = [ "${cfg.keaAddress}/24" ];

        # DHCP from everyone (the relays and VLAN 20's own clients), Kea's failover port from the servers of the pair.
        networking.firewall = {
          allowedUDPPorts = [ 67 ];
          extraCommands = lib.concatMapStrings (source: ''
            iptables -A nixos-fw -p tcp -s ${source} --dport 8005 -j nixos-fw-accept
          '') cfg.haSources;
        };

        # Kea DHCPv4 from nixpkgs' stable series, bound to the Kea address only. kea-sync writes its configuration
        # (./kea-base.json: the subnets, the MSFT and HTTPClient classes, the hot-standby peers and the lease_cmds and ha
        # hooks; plus this host's interface, its place in the pair and NetBox's reservations). The leases persist in
        # /var/lib/kea/kea-leases4.csv (memfile). The control socket is /run/kea/kea4-ctrl-socket.
        services.kea.dhcp4 = {
          enable = true;
          configFile = keaConfig;
        };
        # Not tied to kea-sync: Kea starts from the configuration on its disk, and a restart of kea-sync (a new secret)
        # must not restart Kea, which puts the pair back to waiting. Only a first install has to wait for kea-sync's first
        # configuration. Kea refuses to start while its interface lacks the address, so it waits for that as well. The
        # wait fails after 90 seconds and is tried again, so a missing address does not hold up a deployment for ever.
        systemd.services.kea-dhcp4-server = {
          startLimitIntervalSec = 0;
          serviceConfig = {
            ExecStartPre = lib.escapeShellArgs [
              (lib.getExe waitForConfigAndAddress)
              keaConfig
              cfg.interface
              cfg.keaAddress
            ];
            TimeoutStartSec = 90;
            RestartSec = 5;
          };
        };

        # Sends the names to BIND on dhcp-01, one update for each lease that Kea hands it.
        services.kea.dhcp-ddns = lib.mkIf cfg.ddns {
          enable = true;
          settings =
            let
              domain = name: {
                inherit name;
                key-name = "kea-${host}";
                dns-servers = [
                  {
                    ip-address = addresses.dhcp-01.address;
                    port = 5301;
                  }
                ];
              };
            in
            {
              ip-address = "127.0.0.1";
              port = 53001;
              control-socket = {
                socket-type = "unix";
                socket-name = "kea-ddns-ctrl-socket";
              };
              tsig-keys = [
                {
                  name = "kea-${host}";
                  algorithm = "HMAC-SHA256";
                  secret-file = "/run/credentials/kea-dhcp-ddns-server.service/tsig";
                }
              ];
              forward-ddns.ddns-domains = [ (domain "internal.greyrock.io.") ];
              reverse-ddns.ddns-domains = [ (domain "1.10.in-addr.arpa.") ];
              loggers = [
                {
                  name = "kea-dhcp-ddns";
                  output-options = [ { output = "stdout"; } ];
                  severity = "INFO";
                }
              ];
            };
        };
        systemd.services.kea-dhcp-ddns-server = lib.mkIf cfg.ddns {
          startLimitIntervalSec = 0;
          serviceConfig = {
            LoadCredential = "tsig:${secrets.kea-ddns-tsig.path}";
            Restart = "on-failure";
            RestartSec = 30;
          };
        };
        # On the disk, as BIND's keys are, so names are written after a power cut without OpenBao.
        mySystem.openbaoAgent.secrets.kea-ddns-tsig = lib.mkIf cfg.ddns {
          path = "/var/lib/dns-keys/kea-ddns";
          template = ''{{ with secret "kv/data/hosts/${host}/kea-ddns-tsig" }}{{ .Data.data.secret }}{{ end }}'';
          units = [ "kea-dhcp-ddns-server.service" ];
        };

        # This host reboots itself only while the other server can serve alone: Kea sees both in the normal state and in
        # touch.
        mySystem.autoReboot.checks.kea-peer = lib.getExe (
          pkgs.writeShellApplication {
            name = "reboot-check-kea-peer";
            runtimeInputs = [ pkgs.python3 ];
            text = "python3 ${./kea-ha-check.py}";
          }
        );
      })
    ]
  );
}
