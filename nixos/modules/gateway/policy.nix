# Who may reach what: docs/servers/gateway-rules.md in nftables' words. By address family, where a packet comes from and where it
# goes; "local" is the router itself. A pair that is not here is dropped, and so is what none of its rules accepts.
# A rule is the match alone when it accepts, or a whole rule with its verdict.
{
  lib,
  addresses,
  networks,
}:
let
  inherit (networks) vlans tunnels;
  set = items: "{ ${lib.concatStringsSep ", " items} }";
  zone = name: lib.attrNames (lib.filterAttrs (_: v: v.zone == name) vlans);
  any = "";
  networkOf = import ./network-of.nix { inherit lib; };
  tcp = ports: "tcp dport ${set (map toString ports)}";
  dns = "ip daddr @dns_servers th dport 53 meta l4proto { tcp, udp }";
  ntp = "ip daddr @time_servers udp dport 123";
  noDnsOverTls = [
    "tcp dport 853 counter reject with tcp reset"
    "udp dport 853 counter reject"
  ];
  log = prefix: ''limit rate 10/second burst 50 packets log prefix "${prefix}: " level info'';

  camBlock = "${log "cam-block"} counter drop";

  # Not guest and not Work: they are on their own (owner, 2027-01-02).
  everywhere = lib.genAttrs [ "trusted" "cameras" "setup" "vps" ] (_: [ any ]);
  # A device that asks an outside DNS server is sent to ours, also where it is on the client's own side of the router.
  names = [
    dns
    ntp
  ];
  vpsTo =
    name:
    "iifname \"wg-${name}\" ip daddr ${addresses.envoyExternal} ${
      tcp [
        8080
        8443
      ]
    }";

  # The messages IPv6 needs, which a device of the house may get from anywhere (RFC 4890).
  icmpv6Errors = "icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem }";
  pingIn = "icmpv6 type echo-request limit rate 50/second burst 100 packets";
in
{
  zones = {
    wan = [ networks.wan ];
    # VLANs 10 and 20 and the cluster, behind office-crs309.
    transit = [ networks.transit.interface ];
    trusted = zone "trusted";
    cameras = zone "cameras";
    guest = zone "guest";
    work = zone "work";
    setup = [ networks.trunk ];
    vps = map (n: "wg-${n}") (lib.attrNames tunnels);
  };

  # The IPv4 source addresses each interface accepts.
  sources =
    lib.mapAttrs' (n: v: lib.nameValuePair n [ (networkOf v.address) ]) (
      removeAttrs vlans [ networks.transit.interface ]
    )
    // {
      ${networks.trunk} = [ (networkOf networks.untagged.address) ];
      ${networks.transit.interface} = [
        "10.255.0.0/30"
        "10.1.25.0/24"
      ]
      ++ networks.transit.networks;
    }
    // lib.mapAttrs' (n: t: lib.nameValuePair "wg-${n}" [ t.peer ]) tunnels;

  ipv4 = {
    trusted = everywhere // {
      transit = [ any ];
      # VLAN 30 may use DNS over TLS.
      wan = map (r: "iifname != \"vlan30\" ${r}") noDnsOverTls ++ [ any ];
      local = [
        ''iifname "vlan99" tcp dport 22''
      ];
    };
    transit = everywhere // {
      # VLAN 10's questions to a server outside, which leave by where they came in. Nothing else turns round here.
      transit = names;
      wan = map (r: "ip saddr != 10.1.20.0/24 ${r}") noDnsOverTls ++ [ any ];
      local = [
        "ip saddr { ${addresses.internalNetwork}, 10.1.20.0/24 } tcp dport 22"
      ];
    };
    cameras = lib.genAttrs [ "trusted" "guest" "work" "setup" "vps" "wan" ] (_: [ camBlock ]) // {
      transit = names ++ [ camBlock ];
    };
    guest = {
      transit = names ++ [
        "ip daddr ${addresses.envoyInternal} ${tcp [ 443 ]}"
        # Until step 9 Technitium answers guests with this address.
        "ip daddr ${addresses.envoyExternal} ${
          tcp [
            80
            443
          ]
        }"
        "${log "guest-lan"} counter drop"
      ];
      trusted = [ "${log "guest-lan"} counter drop" ];
      cameras = [ "${log "guest-cam"} counter drop" ];
      wan = noDnsOverTls ++ [ any ];
    };
    work = {
      transit = names;
      wan = [ any ];
    };
    setup = {
      transit = names;
      # The Unleashed masters.
      trusted = [ "ip daddr { 10.1.99.15, 10.1.99.16 }" ];
    };
    vps.transit = names ++ [
      (vpsTo "public-edge")
      "ip daddr { ${addresses.nasServices}, ${addresses.envoyInternal} } ${tcp [ 443 ]}"
    ];
    wan.local = lib.mapAttrsToList (
      _: t: "ip saddr ${t.endpoint} udp dport ${toString t.port}"
    ) tunnels;
    local = {
      # What the router's own services open is in `mySystem.firewall.connect`. ICMP has its rule in the output chain.
      wan = [
        "ip daddr 1.1.1.1 meta l4proto { tcp, udp } th dport 53"
        (tcp [ 443 ])
      ]
      ++ lib.mapAttrsToList (_: t: "ip daddr ${t.endpoint} udp sport ${toString t.port}") tunnels;
      transit = [
        ntp
        "ip daddr ${addresses.envoyInternal} ${tcp [ 443 ]}"
      ];
    };
  };

  # Only guests and what is behind office-crs309 have IPv6.
  ipv6 = {
    transit.wan = [ any ];
    guest = {
      transit = [ "${log "guest-lan"} counter drop" ];
      wan = [ any ];
    };
    wan = {
      transit = [
        icmpv6Errors
        pingIn
      ];
      guest = [
        icmpv6Errors
        pingIn
      ];
    };
    local.wan = [ (tcp [ 443 ]) ];
  };
}
