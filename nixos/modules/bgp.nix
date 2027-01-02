{ config, lib, ... }:
let
  cfg = config.mySystem.bgp;
in
{
  # FRR announcing this host's service address over BGP (trait `bgp`), the way the cluster announces its load balancers: the
  # NAS's, and the one the DNS nodes share (nixos/modules/dns-node/announce.nix). The settings are those of the FRR container
  # the NAS had under TrueNAS; the router's side is home-ops docs/network/router-baseline.md. The host takes no route from a
  # neighbor: it has its default gateway.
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
    importCheck = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether a prefix is announced only while this host has it, so that removing the address withdraws it.";
    };
    timers = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.submodule {
          options = {
            keepalive = lib.mkOption {
              type = lib.types.ints.between 1 65535;
              description = "Seconds between two signs of life.";
            };
            hold = lib.mkOption {
              type = lib.types.ints.between 3 65535;
              description = "Seconds without one after which a neighbor drops this host's routes.";
            };
          };
        }
      );
      default = null;
      description = "The session's timers; null keeps FRR's. Each side offers its own, and the shorter hold time counts.";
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
         ${lib.optionalString (!cfg.importCheck) "no "}bgp network import-check
        ${
          lib.optionalString (
            cfg.timers != null
          ) " timers bgp ${toString cfg.timers.keepalive} ${toString cfg.timers.hold}\n"
        }${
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
        ${lib.concatMapStrings (n: "  network ${n}\n") cfg.networks}${
          lib.concatMapStrings (address: "  neighbor ${address} route-map no-routes in\n") (
            lib.attrNames cfg.neighbors
          )
        } exit-address-family
        exit
        route-map no-routes deny 10
        exit
      '';
    };

    # networkd would otherwise remove the routes FRR installs whenever it restarts.
    systemd.network.config.networkConfig.ManageForeignRoutes = false;

    # Either side may open the session.
    mySystem.firewall = lib.genAttrs [ "allow" "connect" ] (
      _:
      lib.optional (cfg.neighbors != { }) {
        protocols = [ "tcp" ];
        port = 179;
        addresses = lib.attrNames cfg.neighbors;
      }
    );
  };
}
