# The router's BGP: docs/servers/gateway.md, "BGP". Each peer has a filter for both directions.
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
  networkOf = import ./network-of.nix { inherit lib; };

  ownNetworks = map networkOf (
    map (v: v.address) (lib.attrValues (removeAttrs networks.vlans [ networks.transit.interface ]))
    ++ [ networks.untagged.address ]
    ++ map (t: t.address) (lib.attrValues networks.tunnels)
  );
  # A route that is there while the provider's router answers. The default route is announced for as long.
  online = "192.0.2.1/32";

  prefixes =
    name: list:
    lib.concatStrings (
      lib.imap1 (i: p: "ip prefix-list ${name} seq ${toString (i * 5)} permit ${p}\n") list
    );
  peerFilters = lib.concatStrings (
    lib.mapAttrsToList (
      _: p:
      prefixes "from-${p.name}" p.accept
      + ''
        route-map from-${p.name} permit 10
         match ip address prefix-list from-${p.name}
        exit
      ''
    ) cfg.bgpPeers
  );

  # By ARP, because the provider's router need not answer a ping. Three misses in a row, about 15 seconds.
  watch = pkgs.writeShellApplication {
    name = "gateway-provider-watch";
    runtimeInputs = [
      pkgs.iproute2
      pkgs.iputils
      pkgs.jq
    ];
    text = ''
      misses=0
      was=unknown
      while true; do
        router=$(ip -j -4 route show default dev ${networks.wan} | jq -r '.[0].gateway // empty') || router=
        if [ -n "$router" ] && arping -q -f -c 1 -w 2 -I ${networks.wan} "$router" >/dev/null 2>&1; then
          misses=0
          ip route replace blackhole ${online} proto 250
          now=answers
        else
          misses=$((misses + 1))
          now=$was
          if [ $misses -ge 3 ]; then
            ip route del blackhole ${online} proto 250 2>/dev/null || true
            now=silent
          fi
        fi
        if [ "$now" != "$was" ]; then
          echo "the provider's router: $now"
          was=$now
        fi
        sleep 3
      done
    '';
  };
in
{
  options.mySystem.gateway.bgpPeers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          name = lib.mkOption {
            type = lib.types.str;
            description = "The peer's name.";
          };
          asn = lib.mkOption {
            type = lib.types.ints.positive;
            description = "Its AS number.";
          };
          multihop = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Whether it is behind office-crs309.";
          };
          accept = lib.mkOption {
            type = lib.types.nonEmptyListOf lib.types.str;
            description = "What is taken from it, as FRR's prefix lists have it.";
          };
          announce = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Whether it gets the default route and the router's own networks.";
          };
        };
      }
    );
    description = "The BGP peers, by address.";
  };

  config = lib.mkIf config.mySystem.traits.gateway {
    mySystem.gateway.bgpPeers = {
      ${addresses.officeCrs309} = {
        name = "office-crs309";
        asn = 64516;
        multihop = false;
        announce = true;
        # Not 10.1.25.45 yet: until step 3, task 4 it is the cluster's.
        accept = networks.transit.networks ++ [ "${addresses.dnsShared}/32" ];
      };
      ${addresses.k8s-01} = {
        name = "k8s-01";
        asn = 64514;
        # The cluster's load balancers, which are .41 and up.
        accept = [
          "10.1.25.32/27 ge 32"
          "10.1.25.64/26 ge 32"
          "10.1.25.128/25 ge 32"
        ];
      };
      ${addresses.nas} = {
        name = "nas";
        asn = 64515;
        accept = [ "${addresses.nasServices}/32" ];
      };
    };

    mySystem.firewall = lib.genAttrs [ "allow" "connect" ] (_: [
      {
        protocols = [ "tcp" ];
        port = 179;
        addresses = lib.attrNames cfg.bgpPeers;
        interface = networks.transit.interface;
      }
    ]);

    services.frr = {
      bgpd.enable = true;
      config = ''
        router bgp 64513
         bgp router-id 10.1.99.1
         bgp log-neighbor-changes
         timers bgp 10 30
         no bgp default ipv4-unicast
        ${lib.concatStrings (
          lib.mapAttrsToList (
            address: p:
            ''
              neighbor ${address} remote-as ${toString p.asn}
              neighbor ${address} description ${p.name}
              neighbor ${address} update-source ${addresses.gateway.address}
            ''
            + lib.optionalString p.multihop ''
              neighbor ${address} ebgp-multihop 2
            ''
          ) cfg.bgpPeers
        )}
         address-family ipv4 unicast
        ${lib.concatMapStrings (n: "  network ${n}\n") ownNetworks}
          redistribute kernel route-map online
        ${lib.concatStrings (
          lib.mapAttrsToList (
            address: p:
            ''
              neighbor ${address} activate
              neighbor ${address} maximum-prefix 256
              neighbor ${address} route-map from-${p.name} in
              neighbor ${address} route-map ${if p.announce then "to-switch" else "nothing"} out
            ''
            + lib.optionalString p.announce ''
              neighbor ${address} default-originate route-map online
            ''
          ) cfg.bgpPeers
        )}
         exit-address-family
        exit
        ${prefixes "online" [ online ]}
        route-map online permit 10
         match ip address prefix-list online
        exit
        ${prefixes "own" ownNetworks}
        route-map to-switch permit 10
         match ip address prefix-list own
        exit
        route-map nothing deny 10
        exit
        ${peerFilters}
      '';
    };
    # Without a directory for its log no reload takes effect (zariel's hardening.nix).
    systemd.services.frr = {
      startLimitIntervalSec = lib.mkForce 0;
      serviceConfig = {
        LogsDirectory = "frr";
        Restart = lib.mkForce "always";
        RestartSec = lib.mkForce "2s";
      };
    };

    systemd.services.gateway-provider-watch = {
      description = "Announce the default route while the provider's router answers";
      wantedBy = [ "multi-user.target" ];
      after = [ "systemd-networkd.service" ];
      startLimitIntervalSec = 0;
      # Restarted in one go by a switch: ExecStopPost takes the default route away until it runs again.
      stopIfChanged = false;
      serviceConfig = import ./sandbox.nix // {
        ExecStart = lib.getExe watch;
        # Without the watch nobody knows, so the last answer does not stand.
        ExecStopPost = "-${lib.getExe' pkgs.iproute2 "ip"} route del blackhole ${online} proto 250";
        Restart = "always";
        RestartSec = "2s";
        CapabilityBoundingSet = [
          "CAP_NET_ADMIN"
          "CAP_NET_RAW"
        ];
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_NETLINK"
          "AF_PACKET"
        ];
      };
    };
  };
}
