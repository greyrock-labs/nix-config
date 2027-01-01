{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.dhcpNode;
  host = config.networking.hostName;
  secrets = config.mySystem.secrets;
  stateDir = "/var/lib/kea";
  keaConfig = "${stateDir}/kea-dhcp4.conf";
  metricsDir = "/run/kea-config";
  keaSocket = "/run/kea/kea4-ctrl-socket";
  exporterPort = config.services.prometheus.exporters.kea.port;
  base = import ./kea-config.nix {
    inherit lib;
    inherit (cfg) interfaces relayInterface ddns;
    matchbox = if config.mySystem.traits.matchbox then config.mySystem.matchbox.address else null;
  } (lib.importJSON ../kea/kea-base.json);
  kea = config.services.kea.package;
  keaEnvironment = config.systemd.services.kea-dhcp4-server.environment;
  # Kea itself looks at it, with the options and classes this version knows. Without the interfaces, which the build lacks.
  checkedBase =
    pkgs.runCommand "kea-base.json"
      {
        nativeBuildInputs = [ pkgs.jq ];
        env = {
          inherit (keaEnvironment) KEA_HOOKS_PATH;
          KEA_DHCP_DATA_DIR = "/build";
        };
        base = builtins.toJSON base;
        passAsFile = [ "base" ];
      }
      ''
        jq 'del(.Dhcp4.subnet4[].interface) | .Dhcp4."interfaces-config".interfaces = []' "$basePath" >test.json
        ${lib.getExe' kea "kea-dhcp4"} -t test.json
        cp "$basePath" $out
      '';
  waitForInterfaces = pkgs.writeShellApplication {
    name = "kea-wait";
    text = builtins.readFile ./wait-for-interfaces.sh;
  };
in
{
  # Kea without a partner. It starts from its own disk, and kea-config brings it what this repository says.
  config = lib.mkIf config.mySystem.traits.dhcpNode {
    services.kea.dhcp4 = {
      enable = true;
      configFile = keaConfig;
    };
    systemd.services.kea-dhcp4-server = {
      # It waits for its interfaces by itself, and for no address: a network can lack its link for long.
      wants = lib.mkForce [ ];
      after = lib.mkForce [ "systemd-networkd.service" ];
      startLimitIntervalSec = 0;
      serviceConfig = {
        ExecStartPre = lib.escapeShellArgs (
          [
            (lib.getExe waitForInterfaces)
            keaConfig
          ]
          ++ lib.attrValues cfg.interfaces
          ++ [ cfg.relayInterface ]
        );
        TimeoutStartSec = 90;
        RestartSec = 5;
      };
    };

    systemd.services.kea-config = {
      description = "Kea's configuration and reservations, checked and given to Kea";
      wantedBy = [ "multi-user.target" ];
      environment = {
        inherit (keaEnvironment) KEA_HOOKS_PATH KEA_HOOK_SCRIPTS_PATH;
        BASE = "${cfg.keaBase}";
        # LoadCredential's directory.
        RESERVATIONS = "/run/credentials/kea-config.service/reservations";
        OUT = keaConfig;
        METRIC = "${metricsDir}/kea.prom";
        KEA = lib.getExe' kea "kea-dhcp4";
        PYTHONDONTWRITEBYTECODE = "1";
      }
      // lib.optionalAttrs cfg.ddns { HOSTNAMES = builtins.toJSON cfg.hostnames; };
      startLimitIntervalSec = 0;
      serviceConfig = {
        ExecStart = "${lib.getExe pkgs.python3} ${./kea-config.py}";
        # Also when it could not start, for example without the reservations.
        ExecStopPost = "${lib.getExe pkgs.python3} ${./kea-config.py} stopped";
        LoadCredential = "reservations:${config.sops.secrets.reservations.path}";
        # Kea's user and directories, for its control socket and its configuration.
        DynamicUser = true;
        User = "kea";
        StateDirectory = "kea";
        RuntimeDirectory = "kea";
        RuntimeDirectoryMode = "0750";
        RuntimeDirectoryPreserve = true;
        ReadWritePaths = [ metricsDir ];
        UMask = "0077";
        Restart = "always";
        RestartSec = 5;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };
    systemd.tmpfiles.rules = [ "d ${metricsDir} 0755 kea kea -" ];
    services.prometheus.exporters.node.extraFlags = [ "--collector.textfile.directory=${metricsDir}" ];

    # The whole file is one secret (docs/servers/dns-redesign.md, "Reservations"), which scripts/reservations.py changes.
    sops.secrets.reservations = {
      sopsFile = config.mySystem.sops.directory + "/${host}/reservations";
      format = "binary";
      restartUnits = [ "kea-config.service" ];
    };

    # Sends the names to BIND on this host, one update for each lease that Kea hands it.
    services.kea.dhcp-ddns = lib.mkIf cfg.ddns {
      enable = true;
      settings =
        let
          domain = name: {
            inherit name;
            key-name = "kea-${host}";
            dns-servers = [
              {
                ip-address = "127.0.0.1";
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
      wants = lib.mkForce [ ];
      after = lib.mkForce [ ];
      startLimitIntervalSec = 0;
      serviceConfig = {
        LoadCredential = "tsig:${secrets.kea-ddns-tsig.path}";
        RestartSec = 30;
      };
    };
    mySystem.secrets.kea-ddns-tsig = lib.mkIf cfg.ddns {
      values.secret = {
        path = "hosts/${host}/kea-ddns-tsig";
        key = "secret";
      };
      content = v: v.secret;
      units = [ "kea-dhcp-ddns-server.service" ];
    };

    mySystem.dhcpNode.keaBase = checkedBase;

    mySystem.monitoring.ports = [ exporterPort ];
    services.prometheus.exporters.kea = {
      enable = true;
      listenAddress = cfg.address;
      # kea-dhcp-ddns has a socket too, but the exporter (0.7.1) exits when it meets one that is neither DHCPv4 nor DHCPv6.
      targets = [ keaSocket ];
    };
    systemd.services.prometheus-kea-exporter = {
      # It exits when Kea's socket is not there yet, or its address, so it waits, and tries again for as long as Kea does.
      startLimitIntervalSec = 0;
      serviceConfig = {
        ExecStartPre = "${lib.getExe pkgs.bash} -c 'until [ -S ${keaSocket} ]; do ${lib.getExe' pkgs.coreutils "sleep"} 1; done'";
        TimeoutStartSec = 90;
        RestartSec = 5;
        # It shares Kea's directory, and Kea refuses one that others may enter.
        RuntimeDirectoryMode = "0750";
      };
    };
  };
}
