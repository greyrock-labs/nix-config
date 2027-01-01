# Addresses that more than one file needs, each written once. An address only one host or module uses stays there. NetBox is
# the source of truth; this is a copy. `modules/kea/kea-base.json` holds its own, because Kea's configuration is plain JSON.
{
  # The DNS and DHCP pair on VLAN 20: `address` is Technitium's, Caddy's and the host's own, `kea` is Kea's.
  dns-01 = {
    address = "10.1.20.23";
    kea = "10.1.20.29";
  };
  dns-02 = {
    address = "10.1.20.25";
    kea = "10.1.20.30";
  };

  # The router (docs/servers/gateway.md), at its address on the transit to office-crs309: for BIND, the DHCP relay and network
  # boot. Its name is the management address (dns-static.nix). Until step 3 of docs/servers/dns-redesign-plan.md the RB5009
  # has both. And office-crs309's own address there.
  gateway.address = "10.255.0.1";
  officeCrs309 = "10.255.0.2";

  # The DNS nodes (docs/servers/dns-redesign.md, "The DNS nodes").
  ns-01.address = "10.1.20.34";
  ns-02.address = "10.1.20.35";
  ns-03.address = "10.1.20.36";

  # The upstream resolvers' public addresses.
  resolver-01 = "192.210.150.84";
  resolver-02 = "64.188.8.13";

  # The cluster nodes. A pod's traffic leaves from its node's address; the VPSs' tunnels admit only k8s-01's, where
  # Prometheus and Alertmanager run.
  k8s-01 = "10.1.20.10";
  k8s-02 = "10.1.20.31";
  k8s-03 = "10.1.20.33";

  # The NAS: its own address, and the one its services (bao.greyrock.io, s3.greyrock.io) answer on.
  nas = "10.1.20.12";
  nasServices = "10.1.25.21";

  # The address all DNS nodes share (docs/servers/dns-redesign.md, "The shared address"), and the cluster's BIND, which they ask
  # for the names of its apps.
  dnsShared = "10.1.25.22";
  clusterDns = [ "10.1.25.45" ];

  # BGP: the switch office-crs309, which the DNS nodes announce the shared address to, and the router behind it, which the NAS
  # has a session with too.
  bgpNeighbors = {
    office-crs309."10.1.20.1".asn = 64516;
    gateway."10.255.0.1" = {
      asn = 64513;
      multihop = 2;
    };
  };

  # The cluster's gateways.
  envoyExternal = "10.1.25.41";
  envoyInternal = "10.1.25.42";

  # VLAN 10, where the desktops are.
  internalNetwork = "10.1.10.0/24";

  # time1 to time4.internal.greyrock.io
  ntp = [
    "10.1.20.16"
    "10.1.20.17"
    "10.1.20.18"
    "10.1.20.19"
  ];
}
