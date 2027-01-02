{ ... }:
let
  addresses = import ../../addresses.nix;
  self = addresses.dns-01;
  peer = addresses.dns-02;
in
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
    # Needs the keys in /var/lib/sbctl before it is deployed (docs/migration/secure-boot.md).
    boot.secureBoot.enable = true;
    # Until this machine is installed again or retired; a new server with Secure Boot has systemd-boot.
    boot.limine.enable = true;

    # Static, as Fedora's NetworkManager has it (home-ops ansible/dns/inventory.yaml and playbook.yaml, tag `network`;
    # read with ip -br a, ip route and resolvectl dns, 2026-12-22): Kea serves DHCP here, so the host never takes its own
    # address from it. The first address is Technitium's, Caddy's, the TFTP server's and the OpenBao unlocker's, the
    # second Kea's. DNS from both dns hosts; NTP from the four servers Kea hands every VLAN 20 client (kea-base.json).
    # IPv6 from router advertisements, as before.
    network.static = {
      macAddress = "48:21:0b:5a:4f:a7";
      address = "${self.address}/24";
      gateway = "10.1.20.1";
      dns = [
        addresses.dns-01.address
        addresses.dns-02.address
      ];
      inherit (addresses) ntp;
    };

    dns = {
      inherit (self) address;
      peer.address = peer.address;
    };

    kea = {
      interface = "enp85s0";
      inherit (self) address;
      keaAddress = self.kea;
      serverName = "dns-01";
    };

    # Deploys 30 minutes after dns-02 (docs/servers/README.md, "Deployment: comin").
    comin.deployDelay = 1800;

    autoReboot.schedule = "*-*-01/2 04:30:00";

    traits = {
      server = true;
      sshServer = true;
      comin = true;
      nodeExporter = true;
      smartctlExporter = true;
      # AppRole dns-01, policy host-dns-01, bound to 10.1.20.23/32.
      openbaoAgent = true;
      dns = true;
      kea = true;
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
