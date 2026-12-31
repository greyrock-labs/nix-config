# Knot Resolver and the site for its metrics with a VPS resolver's own settings, in a VM, and home's side in another. CI runs
# it when something in it changed (scripts/flake-vm-tests.sh). To run it alone, on a machine with /dev/kvm:
#   nix build -L .#checks.x86_64-linux.knot
#
# Not covered: recursion and DNSSEC validation (a VM has no internet), the tunnel, the firewall, and Caddy's HTTPS sites.
{
  pkgs,
  resolver, # the host, from nixosConfigurations
}:
let
  host = resolver.config;
  address = host.mySystem.wgHome.address;
  name = "${host.networking.hostName}.internal.greyrock.io";
  allowed = builtins.head host.mySystem.resolver.dnsClients;
  # In the internal network, which may reach the VPS's web pages but not its DNS.
  refused = "10.1.10.9";
  site = "http://:9153";
in
pkgs.testers.runNixOSTest {
  name = "knot";

  nodes.server =
    { lib, ... }:
    {
      imports = [ ../modules/knot-resolver.nix ];
      mySystem.knot = {
        enable = true;
        inherit (host.mySystem.knot) settings;
      };
      services.caddy = {
        enable = true;
        virtualHosts.${site}.extraConfig = host.services.caddy.virtualHosts.${site}.extraConfig;
      };
      networking = {
        useDHCP = false;
        interfaces.eth1.ipv4.addresses = lib.mkForce [
          {
            inherit address;
            prefixLength = 8;
          }
        ];
        # Off, so that what is refused here is refused by Knot and Caddy themselves.
        firewall.enable = false;
      };
      virtualisation = {
        cores = 2;
        memorySize = 1536;
      };
    };

  nodes.client =
    { lib, pkgs, ... }:
    {
      networking = {
        useDHCP = false;
        interfaces.eth1.ipv4.addresses = lib.mkForce (
          map
            (a: {
              address = a;
              prefixLength = 8;
            })
            [
              allowed
              refused
            ]
        );
        hosts.${address} = [ name ];
      };
      environment.systemPackages = [ pkgs.dig ];
    };

  testScript = ''
    start_all()
    server.wait_for_unit("knot-resolver.service")
    server.wait_for_unit("caddy.service")
    server.wait_for_open_port(9153, "${address}")
    client.wait_for_unit("multi-user.target")

    dig = "dig +tries=1 +time=5 @${address} "
    check = "upstream-check.internal.greyrock.io"

    with subtest("home's resolvers get the check name, over UDP and TCP"):
        for options in ["", "+tcp "]:
            answer = client.succeed(f"{dig}{options}-b ${allowed} +short a.b.{check}")
            assert answer.strip() == "192.0.2.53", answer

    with subtest("any other client is refused"):
        assert "status: REFUSED" in client.succeed(f"{dig}-b ${refused} {check}")

    with subtest("Knot's metrics and nothing else of its API, by address and by host name"):
        for host in ["${address}", "${name}"]:
            assert "resolver_request_total" in client.succeed(f"curl -sf http://{host}:9153/knot/metrics")
            for path in ["", "v1/config", "knot/metrics/../../v1/config"]:
                client.fail(f"curl -sf --path-as-is http://{host}:9153/{path}")
            client.fail(f"curl -sf --max-time 5 http://{host}:8453/v1/config")

    with subtest("it answers after a reload and after its main process is killed"):
        server.succeed("systemctl reload knot-resolver.service")
        client.succeed(f"{dig}-b ${allowed} +short {check} | grep -x 192.0.2.53")
        server.succeed("systemctl kill -s KILL --kill-whom=main knot-resolver.service")
        client.wait_until_fails(f"{dig}-b ${allowed} +short {check} | grep -x 192.0.2.53")
        client.wait_until_succeeds(f"{dig}-b ${allowed} +short {check} | grep -x 192.0.2.53")
  '';
}
