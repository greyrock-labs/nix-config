{ ... }:
{
  # The first DNS and DHCP server on the Servers VLAN (20): Technitium cluster primary and Kea hot-standby primary,
  # replacing the Fedora IoT host that home-ops ran (ansible/dns, inventory host dns-01; docker/dns-01; removed in #1880).
  # docs/servers/README.md has what the install needs and the state to carry over. The same role as dns-02, with its own
  # values, plus what only the primary runs: dns-sync, netboot, the Technitium backup and the OpenBao unlocker.
  imports = [
    ./hardware.nix
    ./disko.nix
  ];

  mySystem = {
    boot.enable = true;

    # Static, as Fedora's NetworkManager has it (home-ops ansible/dns/inventory.yaml and playbook.yaml, tag `network`;
    # read with ip -br a, ip route and resolvectl dns, 2026-12-22): Kea serves DHCP here, so the host never takes its own
    # address from it. The first address is Technitium's, Caddy's, the TFTP server's and the OpenBao unlocker's, the
    # second Kea's. DNS from both dns hosts; NTP from the four servers Kea hands every VLAN 20 client (kea-base.json).
    # IPv6 from router advertisements, as before.
    network.static = {
      macAddress = "48:21:0b:5a:4f:a7";
      address = "10.1.20.23/24";
      extraAddresses = [ "10.1.20.29/24" ];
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
      address = "10.1.20.23";
      keaAddress = "10.1.20.29";
      peer = {
        address = "10.1.20.25";
        keaAddress = "10.1.20.30";
      };
    };

    # Deploys 30 minutes after dns-02 (docs/servers/README.md, "Deployment: comin").
    comin.deployDelay = 1800;

    traits = {
      server = true;
      sshServer = true;
      comin = true;
      nodeExporter = true;
      smartctlExporter = true;
      # AppRole dns-01, policy host-dns-01, bound to 10.1.20.23/32.
      openbaoAgent = true;
      dns = true;
      # Only on the cluster primary (dns-02 gets the records by zone transfer).
      dnsSync = true;
      netboot = true;
      technitiumBackup = true;
      openbaoUnseal = true;
    };
  };

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
