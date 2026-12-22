{ ... }:
{
  # Upstream DNS resolver for home on a RackNerd VPS in Chicago, replacing the Fedora IoT host that home-ops runs
  # (ansible/dns-upstream, docker/resolver-02). docs/servers/README.md has what the install still needs and the state
  # to carry over.
  imports = [ ./hardware.nix ];

  mySystem = {
    # GRUB on /dev/vda (BIOS), swap beside zram, one ext4 volume.
    disk.bios.enable = true;

    # RackNerd has no DHCP: the address it assigned, as in home-ops ansible/dns-upstream/templates/resolver-02.nmconnection
    # and read on the host (ip -br a, ip route, 2026-12-22). Quad9 for DNS (the module's default). No global IPv6
    # address today; router advertisements are accepted as on Fedora.
    network.static = {
      macAddress = "00:16:3c:97:22:4d";
      address = "64.188.8.13/24";
      gateway = "64.188.8.1";
    };

    # home-ops ansible/dns-upstream/inventory.yaml (wg_address, wg_router_address, wg_router_port); office-gw's public
    # key as `wg show wg-home` printed it on the host.
    wgHome = {
      address = "10.254.53.6";
      routerAddress = "10.254.53.5";
      port = 51832;
      routerPublicKey = "eEevYT2ANl4lL/d7zSfjkIaclYt+yW66vjxNiCP/Slw=";
    };

    traits = {
      server = true;
      sshServer = true;
      comin = true;
      nodeExporter = true;
      # AppRole resolver-02, policy host-resolver-02, bound to the tunnel address 10.254.53.6.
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
