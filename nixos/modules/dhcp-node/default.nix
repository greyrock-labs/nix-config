{ config, lib, ... }:
let
  addresses = import ../../addresses.nix;
  cfg = config.mySystem.dhcpNode;
  unknown = lib.subtractLists (map (s: toString s.id)
    (lib.importJSON ../kea/kea-base.json).Dhcp4.subnet4
  ) (lib.attrNames cfg.interfaces);
  relayed = [
    addresses.internalNetwork
    "10.1.20.0/24"
  ];
in
{
  imports = [ ./kea.nix ];

  # DHCP and the names of the house on the router (docs/servers/dns-redesign.md, "The gateway"): one Kea, and the BIND
  # where internal.greyrock.io is changed. Both start with nothing else running. The host has the trait `sops`.
  options.mySystem.traits.dhcpNode = lib.mkEnableOption "the house's DHCP server, Kea, and BIND with the internal zones";

  options.mySystem.dhcpNode = {
    address = lib.mkOption {
      type = lib.types.str;
      default = addresses.gateway.address;
      defaultText = lib.literalMD "`gateway` in `nixos/addresses.nix`";
      description = "The address where the relay reaches Kea and the DNS nodes reach BIND.";
    };
    interfaces = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      example = {
        "1" = "vlan1";
        "50" = "vlan50";
      };
      description = "The interface of each network that the router is in, by the network's `id` in `kea-base.json`.";
    };
    relayInterface = lib.mkOption {
      type = lib.types.str;
      example = "vlan4090";
      description = "The interface with `address`, on which office-crs309 passes on requests from VLANs 10 and 20.";
    };
    ddns = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether Kea registers its clients' names in BIND. Reserved devices then keep their lease for 7 days.";
    };
    hostnames = lib.mkOption {
      type = lib.types.either (lib.types.enum [ "all" ]) (
        lib.types.nonEmptyListOf (lib.types.strMatching "[a-z0-9-]+")
      );
      default = "all";
      example = [
        "k8s-03"
        "office-tv"
      ];
      description = "With `ddns`: which reserved devices get their name.";
    };
    keaBase = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      internal = true;
      description = "Kea's configuration without the reservations.";
    };
  };

  config = lib.mkIf config.mySystem.traits.dhcpNode {
    assertions = [
      {
        assertion = config.mySystem.traits.sops && !config.mySystem.traits.kea;
        message = "mySystem.traits.dhcpNode needs mySystem.traits.sops, and not mySystem.traits.kea, which is for the old pair.";
      }
      {
        # The build's check of the configuration leaves the interfaces out (kea.nix).
        assertion = unknown == [ ];
        message = "mySystem.dhcpNode.interfaces: kea-base.json has no network ${toString unknown}.";
      }
    ];

    mySystem.bind = {
      enable = true;
      inherit (cfg) address;
      internal = {
        role = "primary";
        updaters = lib.optional cfg.ddns config.networking.hostName;
      };
    };

    mySystem.firewall.allow =
      map (interface: {
        protocols = [ "udp" ];
        port = 67;
        inherit interface;
      }) (lib.attrValues cfg.interfaces)
      ++ [
        # The relay, and the clients behind it, which renew with their own address. The relay sends from its address in the
        # client's network or from the one on the transit.
        {
          protocols = [ "udp" ];
          port = 67;
          interface = cfg.relayInterface;
          addresses = relayed ++ [ addresses.officeCrs309 ];
        }
      ];

    mySystem.monitoring.ports = [ config.services.prometheus.exporters.bind.port ];
    services.prometheus.exporters.bind.listenAddress = cfg.address;
    systemd.services.prometheus-bind-exporter = {
      startLimitIntervalSec = 0;
      serviceConfig.RestartSec = 5;
    };
  };
}
