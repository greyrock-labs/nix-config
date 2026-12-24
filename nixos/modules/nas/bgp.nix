{ config, lib, ... }:
let
  cfg = config.mySystem.bgp;
in
{
  # FRR announcing this host's service address over BGP (trait `bgp`), the way the cluster announces its load balancers.
  # The settings are those of the FRR container the NAS had under TrueNAS; the router's side is home-ops
  # docs/network/router-baseline.md.
  options.mySystem.traits.bgp = lib.mkEnableOption "FRR announcing the host's service addresses over BGP";

  options.mySystem.bgp = {
    asn = lib.mkOption {
      type = lib.types.ints.positive;
      description = "This host's AS number.";
    };
    routerId = lib.mkOption {
      type = lib.types.str;
      description = "The BGP router id.";
    };
    networks = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = "The prefixes to announce.";
    };
    neighbors = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            asn = lib.mkOption {
              type = lib.types.ints.positive;
              description = "The neighbor's AS number.";
            };
            multihop = lib.mkOption {
              type = lib.types.nullOr lib.types.ints.positive;
              default = null;
              description = "Hops allowed to a neighbor that is not on this subnet.";
            };
          };
        }
      );
      description = "The neighbors, by address.";
    };
  };

  config = lib.mkIf config.mySystem.traits.bgp {
    services.frr = {
      bgpd.enable = true;
      config = ''
        no ipv6 forwarding
        router bgp ${toString cfg.asn}
         bgp router-id ${cfg.routerId}
         no bgp ebgp-requires-policy
         no bgp network import-check
        ${
          lib.concatStrings (
            lib.mapAttrsToList (
              address: n:
              " neighbor ${address} remote-as ${toString n.asn}\n"
              + lib.optionalString (
                n.multihop != null
              ) " neighbor ${address} ebgp-multihop ${toString n.multihop}\n"
            ) cfg.neighbors
          )
        } address-family ipv4 unicast
        ${lib.concatMapStrings (n: "  network ${n}\n") cfg.networks} exit-address-family
        exit
      '';
    };

    # networkd would otherwise remove the routes FRR installs whenever it restarts.
    systemd.network.config.networkConfig.ManageForeignRoutes = false;

    # Either side may open the session.
    networking.firewall.extraCommands = lib.concatMapStrings (address: ''
      iptables -A nixos-fw -p tcp -s ${address} --dport 179 -j nixos-fw-accept
    '') (lib.attrNames cfg.neighbors);
  };
}
