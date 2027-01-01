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

  # Two machines that do not come: step 4, task 5 of docs/servers/dns-redesign-plan.md takes them out. Each was to take over one of
  # Kea's two addresses, so `kea` is the same as above; only one machine at a time has it.
  dhcp-01 = {
    address = "10.1.20.27";
    kea = "10.1.20.29";
  };
  dhcp-02 = {
    address = "10.1.20.28";
    kea = "10.1.20.30";
  };

  # These two do not come either: step 2, task 2 gives their addresses to ns-01 and ns-02.
  dns-03.address = "10.1.20.34";
  util-01.address = "10.1.20.35";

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

  # The address all DNS nodes share (docs/servers/dns-redesign.md, "The shared address"), and the two name servers of the
  # cluster they copy greyrock.io from.
  dnsShared = "10.1.25.22";
  clusterDns = [
    "10.1.25.45"
    "10.1.25.46"
  ];

  # Whom the NAS and the DNS nodes announce their addresses to: office-gw, and office-crs309 behind it.
  bgpNeighbors = {
    "10.1.20.1".asn = 64516;
    "10.255.0.1" = {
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
