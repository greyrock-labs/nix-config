{ ... }:
let
  addresses = import ../../addresses.nix;
in
{
  # Upstream DNS resolver for home on a RackNerd VPS in New York, the same role as resolver-02 with this host's
  # values. It replaces the Fedora IoT host home-ops ran with ansible/dns-upstream and docker/resolver-01 (removed in
  # home-ops #1870);
  # docs/servers/README.md has what its install needs and the state carried over.
  imports = [ ./hardware.nix ];

  mySystem = {
    # GRUB on /dev/vda (BIOS), swap beside zram, one ext4 volume.
    disk.bios.enable = true;

    # RackNerd has no DHCP: the address it assigned, as the Fedora host has it (home-ops
    # ansible/dns-upstream/templates/resolver-01.nmconnection, until #1870) and read on it (ip -br a, ip route, 2026-12-22). Quad9
    # for DNS (the module's default). No global IPv6 address today; router advertisements are accepted as on Fedora.
    network.static = {
      macAddress = "00:16:3c:d7:2b:b4";
      address = "${addresses.resolver-01}/25";
      gateway = "192.210.150.1";
    };

    # home-ops ansible/dns-upstream/inventory.yaml (wg_address, wg_router_address, wg_router_port; removed in #1870);
    # office-gw's public key as `wg show wg-home` printed it on the host.
    wgHome = {
      address = "10.254.53.2";
      routerAddress = "10.254.53.1";
      port = 51831;
      routerPublicKey = "gD4kVXvyZmWsW4PKubsyjPG8qrHcOfAsc0qOtYRwkxA=";
    };

    # Deploys 30 minutes after resolver-02 (docs/servers/README.md, "Deployment: comin").
    comin.deployDelay = 1800;

    autoReboot.schedule = "Thu *-*-* 04:30:00";

    traits = {
      server = true;
      sshServer = true;
      comin = true;
      nodeExporter = true;
      # AppRole resolver-01, policy host-resolver-01, bound to the tunnel address 10.254.53.2.
      openbaoAgent = true;
      wgHome = true;
      resolver = true;
      crowdsec = true;
      geoBlock = true;
    };
  };

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
