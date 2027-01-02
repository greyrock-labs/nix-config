# The router's networks, as the RB5009 has them (docs/servers/gateway-rules.md): one list for the links, the firewall and the
# test. `zone` is what the firewall calls it.
{
  trunk = "trunk0";
  wan = "wan0";
  rescue = {
    interface = "rescue0";
    address = "192.168.254.1/24";
  };

  # On the trunk to office-crs309. VLAN 1 is untagged there, so it is the trunk itself.
  vlans = {
    vlan30 = {
      id = 30;
      zone = "trusted";
      address = "10.1.30.1/24";
      mtu = 1500;
    };
    vlan50 = {
      id = 50;
      zone = "trusted";
      address = "10.1.50.1/24";
      mtu = 9000;
    };
    vlan60 = {
      id = 60;
      zone = "cameras";
      address = "10.1.60.1/24";
      mtu = 9000;
    };
    vlan99 = {
      id = 99;
      zone = "trusted";
      address = "10.1.99.1/24";
      mtu = 1500;
    };
    vlan4000 = {
      id = 4000;
      zone = "guest";
      address = "192.168.23.1/24";
      mtu = 9000;
      # The number of its /64 in the provider's /56, and its own prefix.
      subnet = "0xff";
      ula = "fdc0:ffee:215:ff::";
    };
    vlan4001 = {
      id = 4001;
      zone = "work";
      address = "192.168.24.1/24";
      mtu = 9000;
    };
    # To office-crs309, which routes VLANs 10 and 20: their packets come in here.
    vlan4090 = {
      id = 4090;
      zone = "transit";
      address = "10.255.0.1/30";
      mtu = 9000;
    };
  };
  untagged = {
    zone = "setup";
    address = "10.1.1.1/24";
  };

  transit = {
    interface = "vlan4090";
    switch = "10.255.0.2";
    ula = "fdc0:ffee:215:fe::1/64";
    switchUla = "fdc0:ffee:215:fe::2";
    # What is behind the switch.
    networks = [
      "10.1.10.0/24"
      "10.1.20.0/24"
      "10.255.255.10/32"
    ];
    ulas = [
      "fdc0:ffee:215:a::/64"
      "fdc0:ffee:215:14::/64"
    ];
  };

  # The VPSs dial in. `endpoint` is where from.
  tunnels = {
    public-edge = {
      address = "10.254.45.1/24";
      peer = "10.254.45.2";
      port = 51822;
      endpoint = "104.168.59.58";
    };
    resolver-01 = {
      address = "10.254.53.1/30";
      peer = "10.254.53.2";
      port = 51831;
      endpoint = (import ../../addresses.nix).resolver-01;
    };
    resolver-02 = {
      address = "10.254.53.5/30";
      peer = "10.254.53.6";
      port = 51832;
      endpoint = (import ../../addresses.nix).resolver-02;
    };
    fluxer = {
      address = "10.254.46.1/30";
      peer = "10.254.46.2";
      port = 51833;
      endpoint = "192.3.55.67";
    };
  };
}
