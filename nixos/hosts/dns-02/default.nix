{ ... }:
{
  # The second DNS and DHCP server on the Servers VLAN (20): Technitium cluster secondary and Kea hot-standby, replacing
  # the Fedora IoT host that home-ops ran (ansible/dns, inventory host dns-02; docker/dns-02; removed in #1875, #1880). docs/servers/README.md
  # has what the install needs and the state to carry over. dns-01 has the same role, its own values, and dns-sync,
  # netboot, the Technitium backup and the OpenBao unseal.
  imports = [
    ./hardware.nix
    ./disko.nix
  ];

  mySystem = {
    boot.enable = true;

    # Static, as Fedora's NetworkManager had it (home-ops ansible/dns/inventory.yaml and playbook.yaml, tag `network`;
    # read with ip -br a, ip route and resolvectl dns, 2026-12-22): Kea serves DHCP here, so the host never takes its own
    # address from it. The first address is Technitium's and Caddy's, the second Kea's. DNS from both dns hosts; NTP
    # from the four servers Kea hands every VLAN 20 client (kea-base.json). IPv6 from router advertisements, as before.
    network.static = {
      macAddress = "48:21:0b:5a:4a:ef";
      address = "10.1.20.25/24";
      extraAddresses = [ "10.1.20.30/24" ];
      gateway = "10.1.20.1";
      dns = [
        "10.1.20.23"
        "10.1.20.25"
      ];
      ntp = [
        "10.1.20.16"
        "10.1.20.17"
        "10.1.20.18"
        "10.1.20.19"
      ];
    };

    dns = {
      interface = "enp85s0";
      address = "10.1.20.25";
      keaAddress = "10.1.20.30";
      peer = {
        address = "10.1.20.23";
        keaAddress = "10.1.20.29";
      };
    };

    traits = {
      server = true;
      sshServer = true;
      comin = true;
      nodeExporter = true;
      smartctlExporter = true;
      # AppRole dns-02, policy host-dns-02, bound to 10.1.20.25/32.
      openbaoAgent = true;
      dns = true;
    };
  };

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
