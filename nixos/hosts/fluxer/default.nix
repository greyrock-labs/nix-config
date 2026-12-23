{ ... }:
{
  # Fluxer for fluxer.cadshosting.com on a RackNerd VPS (nixos/modules/fluxer). It replaces the Fedora IoT host home-ops
  # runs with ansible/fluxer and docker/fluxer; docs/servers/README.md has what was read on it and what its install
  # needs.
  imports = [ ./hardware.nix ];

  mySystem = {
    # GRUB on /dev/vda (BIOS), swap beside zram, one ext4 volume. The Fedora disk is MBR; disko writes GPT.
    disk.bios.enable = true;

    # RackNerd has no DHCP: the address it assigned, as the Fedora host has it (home-ops
    # ansible/fluxer/templates/public.nmconnection) and read on it (ip -br a, ip route, 2026-12-22). Quad9 for DNS (the
    # module's default). No global IPv6 address today; router advertisements are accepted as on Fedora.
    network.static = {
      macAddress = "00:16:3c:d1:35:f6";
      address = "192.3.55.67/25";
      gateway = "192.3.55.1";
    };

    # office-gw's side of wg-fluxer (port 51833); its public key as `wg show wg-home` printed it on the host. Unlike
    # public-edge's, this tunnel installs a route for each allowed IP, as wg-quick did.
    wgHome = {
      address = "10.254.46.2";
      routerAddress = "10.254.46.1";
      port = 51833;
      routerPublicKey = "7II+pDSPwZGnBBUVci5Bsw/llY9mzshhhcgTLpp7D1k=";
    };

    fluxer.publicAddress = "192.3.55.67";

    # Deploys 30 minutes after the first servers (docs/servers/README.md, "Deployment: comin").
    comin.deployDelay = 1800;

    traits = {
      server = true;
      # sshd on port 22, as on Fedora (`sshd -T`: port 22).
      sshServer = true;
      comin = true;
      nodeExporter = true;
      # AppRole fluxer, policy host-fluxer, bound to the tunnel address 10.254.46.2.
      openbaoAgent = true;
      wgHome = true;
      fluxer = true;
      crowdsec = true;
      geoBlock = true;
    };
  };

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
