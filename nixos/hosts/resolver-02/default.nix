{ ... }:
let
  addresses = import ../../addresses.nix;
in
{
  # Upstream DNS resolver for home on a RackNerd VPS in Chicago. It replaced the Fedora IoT host home-ops ran with
  # ansible/dns-upstream and docker/resolver-02 (removed in home-ops #1867); docs/servers/README.md has its install
  # and the state carried over.
  imports = [ ./hardware.nix ];

  mySystem = {
    # GRUB on /dev/vda (BIOS), swap beside zram, one ext4 volume.
    disk.bios.enable = true;

    # RackNerd has no DHCP: the address it assigned, as the Fedora host had it (home-ops
    # ansible/dns-upstream/templates/resolver-02.nmconnection, until #1867) and read on it (ip -br a, ip route, 2026-12-22). Quad9 for DNS (the module's default). No global IPv6
    # address today; router advertisements are accepted as on Fedora.
    network.static = {
      macAddress = "00:16:3c:97:22:4d";
      address = "${addresses.resolver-02}/24";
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

    # Knot Resolver; resolver-01 follows once this one has proven itself (docs/servers/dns-redesign-plan.md, step 1).
    resolver.knot = true;

    autoReboot.schedule = "*-*-02/2 04:30:00";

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
