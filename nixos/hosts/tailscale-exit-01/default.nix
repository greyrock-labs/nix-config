{ ... }:
{
  # Tailscale subnet router and exit node on the Servers VLAN (20), replacing the Fedora IoT host that home-ops ran
  # (ansible/tailscale-exit-01, docker/tailscale-exit-01). docs/servers/README.md has the install and the state to
  # carry over.
  imports = [
    ./hardware.nix
    ./disko.nix
  ];

  mySystem = {
    boot.enable = true;

    # Only eno1 is cabled. Address 10.1.20.20 from Kea's reservation (NetBox), DNS and NTP from the same lease, as on
    # Fedora.
    network.dhcpInterface = "eno1";

    # The home prefixes, as home-ops advertised them (02-tailscale TS_ROUTES): VLANs 10, 20, 30, 50, 60, 99 and the
    # load-balancer pool 10.1.25.0/24.
    tailscaleRouter.routes = [
      "10.1.10.0/24"
      "10.1.20.0/24"
      "10.1.25.0/24"
      "10.1.30.0/24"
      "10.1.50.0/24"
      "10.1.60.0/24"
      "10.1.99.0/24"
    ];

    autoReboot.schedule = "Thu *-*-* 04:30:00";

    traits = {
      server = true;
      tailscaleRouter = true;
      nodeExporter = true;
      smartctlExporter = true;
      comin = true;
      sshServer = true;
    };
  };

  # Set once at the first install and never changed afterwards.
  system.stateVersion = "26.11";
}
