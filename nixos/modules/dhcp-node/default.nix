{
  config,
  lib,
  pkgs,
  ...
}:
let
  addresses = import ../../addresses.nix;
  zones = import ../bind/internal-zones.nix;
  cfg = config.mySystem.dhcpNode;
  inherit (config.mySystem) kea;
  keaSocket = "/run/kea/kea4-ctrl-socket";
in
{
  # A DHCP node (docs/servers/dns-redesign.md, "The DHCP nodes"): one server of the Kea pair, and BIND with the internal
  # zones. It has to start with nothing else running, so nothing here waits for OpenBao, NetBox or DNS once it has run.
  options.mySystem.traits.dhcpNode = lib.mkEnableOption "a DHCP node: Kea, kea-sync and BIND with the internal zones";

  options.mySystem.dhcpNode.partner = lib.mkOption {
    type = lib.types.enum (lib.attrNames addresses);
    example = "dhcp-02";
    description = "The other DHCP node.";
  };

  config = lib.mkIf config.mySystem.traits.dhcpNode {
    mySystem = {
      traits.kea = true;
      # No Caddy here: NetBox's signed webhook goes straight to kea-sync.
      kea.syncListen = kea.address;
      bind = {
        enable = true;
        inherit (kea) address;
      };
      # The Kea address moves between machines; two of them must never have it at once.
      network.static.probeExtraAddresses = true;

      monitoring.ports = [
        config.services.prometheus.exporters.bind.port
      ]
      ++ lib.optional kea.active config.services.prometheus.exporters.kea.port;

      # The check of the DHCP pair is in ../kea. This one: the other node still answers for every internal zone.
      autoReboot.checks.bind-peer = lib.getExe (
        pkgs.writeShellApplication {
          name = "reboot-check-bind-peer";
          runtimeInputs = [ pkgs.dig ];
          text = ''
            for zone in ${toString ([ zones.internal ] ++ zones.reverse)}; do
              answer=$(dig +short +norecurse +time=3 +tries=2 -p 5301 @${
                addresses.${cfg.partner}.address
              } "$zone" SOA)
              [[ "$answer" == dhcp-01.* ]] || { echo "BIND on ${cfg.partner} does not answer for $zone"; exit 1; }
            done
          '';
        }
      );
    };

    # NetBox's requests leave from its cluster node's address.
    networking.firewall.extraCommands = lib.concatMapStrings (node: ''
      iptables -A nixos-fw -p tcp -s ${addresses.${node}} --dport 8090 -j nixos-fw-accept
    '') (lib.filter (lib.hasPrefix "k8s-") (lib.attrNames addresses));

    services.prometheus.exporters = {
      bind.listenAddress = kea.address;
      kea = lib.mkIf kea.active {
        enable = true;
        listenAddress = kea.address;
        # kea-dhcp-ddns has a socket too, but the exporter (0.7.1) exits when it meets one that is neither DHCPv4 nor DHCPv6.
        targets = [ keaSocket ];
      };
    };
    systemd.services = {
      prometheus-bind-exporter = {
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
      };
      prometheus-kea-exporter = lib.mkIf kea.active {
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        # It exits when Kea's socket is not there yet, so it waits, and tries again for as long as Kea does.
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
  };
}
