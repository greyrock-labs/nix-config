{ config, lib, ... }:
let
  cfg = config.mySystem.firewall;
  rule = lib.types.submodule {
    options = {
      protocols = lib.mkOption {
        type = lib.types.nonEmptyListOf (
          lib.types.enum [
            "tcp"
            "udp"
          ]
        );
        description = "The protocols.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        description = "The destination port.";
      };
      addresses = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "10.1.20.0/24" ];
        description = "The IPv4 addresses or networks at the other end; empty for any, which needs `interface`.";
      };
      interface = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "The one interface the rule is for; null for all.";
      };
    };
  };
in
{
  # "This port, from these addresses", said once by the module of a service and not in the words of one firewall. Here it
  # becomes iptables rules. The router (docs/servers/gateway.md) has nftables and a firewall of its own, which reads the same
  # two lists: step 3 of docs/servers/dns-redesign-plan.md.
  options.mySystem.firewall = {
    allow = lib.mkOption {
      type = lib.types.listOf rule;
      default = [ ];
      description = "What may reach a service of this host.";
    };
    connect = lib.mkOption {
      type = lib.types.listOf rule;
      default = [ ];
      description = "What a service of this host has to reach. Only the router restricts that.";
    };
  };

  config = {
    assertions = [
      {
        assertion = lib.all (r: r.addresses != [ ] || r.interface != null) (cfg.allow ++ cfg.connect);
        message = "Every rule of mySystem.firewall needs `addresses` or `interface`.";
      }
    ];
    networking.firewall.extraCommands =
      lib.mkIf (cfg.allow != [ ] && !config.networking.nftables.enable)
        (
          lib.concatMapStrings (
            r:
            lib.concatMapStrings (
              source:
              lib.concatMapStrings (protocol: ''
                iptables -A nixos-fw ${
                  lib.optionalString (r.interface != null) "-i ${r.interface} "
                }-p ${protocol} ${
                  lib.optionalString (source != null) "-s ${source} "
                }--dport ${toString r.port} -j nixos-fw-accept
              '') r.protocols
            ) (if r.addresses == [ ] then [ null ] else r.addresses)
          ) cfg.allow
        );
  };
}
