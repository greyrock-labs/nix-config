# The router's clock, its log and the house's public name: docs/servers/gateway.md.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.gateway;
  addresses = import ../../addresses.nix;
  networks = import ./networks.nix;
in
{
  options.mySystem.gateway = {
    publicName = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "home-wan.greyrock.io";
      description = "The name at deSEC that follows the provider's address. Null writes none.";
    };
    netconsole = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.submodule {
          options = {
            address = lib.mkOption {
              type = lib.types.str;
              description = "The receiver in the cluster.";
            };
            port = lib.mkOption {
              type = lib.types.port;
              description = "Its UDP port.";
            };
          };
        }
      );
      default = null;
      description = "Where the kernel's last words go, past everything that can fail. Null sends none.";
    };
  };

  config = lib.mkIf config.mySystem.traits.gateway (
    lib.mkMerge [
      {
        # The cluster's names, which the router's own DNS server does not have.
        networking.hosts.${addresses.envoyInternal} = [
          "logs-insert.greyrock.io"
          "niks3.greyrock.io"
        ];

        # For itself; the house's clients have time1 to time4.
        services.timesyncd.enable = false;
        services.chrony = {
          enable = true;
          servers = addresses.ntp;
        };

        # The journal, with the firewall's lines, to the cluster's VictoriaLogs. While that is away it waits on the disk.
        services.vector = {
          enable = true;
          journaldAccess = true;
          settings = {
            sources.journal = {
              type = "journald";
              current_boot_only = false;
            };
            transforms.entries = {
              type = "remap";
              inputs = [ "journal" ];
              source = ''
                unit = string(._SYSTEMD_UNIT) ?? string(.SYSLOG_IDENTIFIER) ?? "kernel"
                . = compact({
                  "timestamp": .timestamp,
                  "node": "${config.networking.hostName}",
                  "app": replace(unit, r'\.service$', ""),
                  "message": .message,
                  "priority": .PRIORITY
                })
              '';
            };
            sinks.victorialogs = {
              type = "http";
              inputs = [ "entries" ];
              uri = "https://logs-insert.greyrock.io/insert/jsonline?_stream_fields=node,app&_msg_field=message&_time_field=timestamp";
              compression = "gzip";
              encoding.codec = "json";
              framing.method = "newline_delimited";
              healthcheck.enabled = false;
              acknowledgements.enabled = true;
              buffer = {
                type = "disk";
                max_size = 1073741824;
                when_full = "drop_newest";
              };
            };
          };
        };
        systemd.services.vector = {
          unitConfig.StartLimitIntervalSec = lib.mkForce 0;
          serviceConfig = {
            RestartSec = "10s";
            # It would hold up a restart for a minute while the cluster is away. What it has not sent is on the disk.
            TimeoutStopSec = "10s";
          };
        };
      }

      (lib.mkIf (cfg.publicName != null) {
        mySystem.secrets.ddclient-desec = {
          values.token = {
            path = "hosts/gateway/desec-ddclient";
            key = "token";
          };
          content = v: v.token;
          units = [ "ddclient.service" ];
        };
        # The token may write the A and AAAA records of this one name and nothing else.
        services.ddclient = {
          enable = true;
          protocol = "dyndns2";
          server = "update.dedyn.io";
          username = cfg.publicName;
          passwordFile = config.mySystem.secrets.ddclient-desec.path;
          domains = [ cfg.publicName ];
          usev4 = "ifv4, ifv4=${networks.wan}";
          usev6 = "";
          interval = "1min";
        };
        systemd.services.ddclient.startLimitIntervalSec = 0;
      })

      (lib.mkIf (cfg.netconsole != null) {
        boot.kernelModules = [ "netconsole" ];
        # The kernel sends these itself and needs the switch's MAC address for it. After zariel's services.nix.
        systemd.services.gateway-netconsole = {
          description = "Send the kernel's messages to the cluster";
          wantedBy = [ "multi-user.target" ];
          requires = [ "sys-kernel-config.mount" ];
          after = [
            "sys-kernel-config.mount"
            "systemd-networkd.service"
          ];
          startLimitIntervalSec = 0;
          path = [
            pkgs.iproute2
            pkgs.iputils
            pkgs.jq
          ];
          script = ''
            target=/sys/kernel/config/netconsole/cluster
            set=
            while true; do
              mac=$(ip -j neigh show ${networks.transit.switch} dev ${networks.transit.interface} | jq -r 'map(select(.lladdr)) | .[0].lladdr // empty')
              if [ -z "$mac" ]; then
                ping -c 1 -W 1 ${networks.transit.switch} >/dev/null 2>&1 || true
                sleep 5
                continue
              fi
              # The kernel turns it off when the VLAN goes, and not on again when it is back.
              if [ "$mac" != "$set" ] || [ ! -r $target/enabled ] || [ "$(cat $target/enabled)" != 1 ]; then
                if [ -d $target ]; then echo 0 >$target/enabled || true; else mkdir $target; fi
                echo ${networks.transit.interface} >$target/dev_name
                echo ${addresses.gateway.address} >$target/local_ip
                echo ${cfg.netconsole.address} >$target/remote_ip
                echo ${toString cfg.netconsole.port} >$target/remote_port
                echo "$mac" >$target/remote_mac
                echo 1 >$target/enabled
                set=$mac
              fi
              sleep 60
            done
          '';
          postStop = ''
            target=/sys/kernel/config/netconsole/cluster
            if [ -d $target ]; then echo 0 >$target/enabled || true; rmdir $target; fi
          '';
          serviceConfig = {
            Restart = "always";
            RestartSec = "5s";
          };
        };
      })
    ]
  );
}
