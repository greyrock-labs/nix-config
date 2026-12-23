{ ... }:
{
  # The public edge for *.greyrock.io and *.cadshosting.com on a RackNerd VPS: Caddy with the layer4 module passes
  # public TLS, HTTP and SSH through the tunnel to envoy-external (nixos/modules/public-edge.nix). It replaces the
  # Fedora IoT host home-ops runs with ansible/public-edge and docker/public-edge; docs/servers/README.md has what its
  # install needs and the state carried over.
  imports = [ ./hardware.nix ];

  mySystem = {
    # GRUB on /dev/vda (BIOS), swap beside zram, one ext4 volume.
    disk.bios.enable = true;

    # RackNerd has no DHCP: the address it assigned, as the Fedora host has it (home-ops
    # ansible/public-edge/templates/public.nmconnection) and read on it (ip -br a, ip route, 2026-12-22). Quad9 for DNS
    # (the module's default). No global IPv6 address today; router advertisements are accepted as on Fedora.
    network.static = {
      macAddress = "00:16:3c:5e:0e:78";
      address = "104.168.59.58/25";
      gateway = "104.168.59.1";
    };

    # office-gw's side of wg-public-edge (home-ops docs/network/public-edge.md: address 10.254.45.1/24, port 51822); its
    # public key as `wg show public-edge` printed it on the host. The Fedora interface is `public-edge`; here it is
    # wg-home, as on the resolvers.
    wgHome = {
      address = "10.254.45.2";
      routerAddress = "10.254.45.1";
      port = 51822;
      routerPublicKey = "vR1UTz6+KNftVMkOExlYB3xxPQ+O+2tLRUg0RkcKRVo=";
    };

    # Deploys 30 minutes after the first servers (docs/servers/README.md, "Deployment: comin").
    comin.deployDelay = 1800;

    autoReboot.schedule = "Thu *-*-* 04:30:00";

    traits = {
      server = true;
      sshServer = true;
      comin = true;
      nodeExporter = true;
      # AppRole public-edge, policy host-public-edge, bound to the tunnel address 10.254.45.2.
      openbaoAgent = true;
      wgHome = true;
      publicEdge = true;
      crowdsec = true;
      geoBlock = true;
    };
  };

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
