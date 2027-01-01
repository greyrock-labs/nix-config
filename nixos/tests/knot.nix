# Knot Resolver and the site for its metrics with a VPS resolver's own settings, in a VM, and home's side in another. CI runs
# it when something in it changed (scripts/flake-vm-tests.sh). To run it alone, on a machine with /dev/kvm:
#   nix build -L .#checks.x86_64-linux.knot
#
# `client` is the internet's name server as well, which Knot asks in place of the root servers; so nothing is validated here.
# Not covered: recursion from the root and DNSSEC validation (a VM has no internet), the tunnel, the firewall, and Caddy's
# HTTPS sites.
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
  # The internet's name server, and a server in the house that a name on the internet points to.
  authority = "192.0.2.1";
  house = "10.1.20.1";
in
pkgs.testers.runNixOSTest {
  name = "knot";

  nodes.server =
    { lib, pkgs, ... }:
    {
      imports = [ ../modules/knot-resolver.nix ];
      mySystem.knot = {
        enable = true;
        inherit (host.mySystem.knot) publicOnly;
        settings = host.mySystem.knot.settings // {
          # Made-up root servers, and nothing signed.
          lua.script = ''
            modules.load('hints > iterate')
            hints.root({ ['a.root.'] = '${authority}' })
            trust_anchors.remove('.')
          '';
        };
      };
      services.caddy = {
        enable = true;
        virtualHosts.${site}.extraConfig = host.services.caddy.virtualHosts.${site}.extraConfig;
      };
      environment.systemPackages = [ pkgs.iptables ];
      networking = {
        useDHCP = false;
        interfaces.eth1.ipv4.addresses = lib.mkForce [
          {
            inherit address;
            prefixLength = 8;
          }
          {
            address = "192.0.2.2";
            prefixLength = 24;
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
              house
            ]
          ++ [
            {
              address = authority;
              prefixLength = 24;
            }
          ]
        );
        firewall.enable = false;
        hosts.${address} = [ name ];
      };
      environment.systemPackages = [ pkgs.dig ];
      services.coredns = {
        enable = true;
        config = ''
          .:53 {
            bind ${authority}
            file ${pkgs.writeText "root.zone" ''
              $ORIGIN .
              $TTL 1
              @ IN SOA a.root. hostmaster.root. 1 900 60 2419200 1
              @ IN NS a.root.
              a.root. IN A ${authority}
              www.public.example. IN A 198.51.100.10
              trap.example. IN NS ns.trap.example.
              ns.trap.example. IN A ${house}
              good.example. IN NS a.root.
            ''} .
          }
          good.example.:53 {
            bind ${authority}
            log . "{local} {name}"
            template ANY A {
              answer "{{ .Name }} 1 IN A 198.51.100.11"
            }
          }
          trap.example.:53 {
            bind ${house}
            log . "{local} {name}"
            template ANY A {
              answer "{{ .Name }} 1 IN A 198.51.100.11"
            }
          }
        '';
      };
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

    with subtest("a name on the internet cannot send Knot's questions into the house"):
        client.wait_for_unit("coredns.service")
        client.wait_until_succeeds(f"{dig}-b ${allowed} +short www.public.example | grep -x 198.51.100.10")
        client.succeed(f"{dig}-b ${allowed} +short www.good.example | grep -x 198.51.100.11")
        answer = client.execute("dig +tries=1 +time=15 @${address} -b ${allowed} www.trap.example")[1]
        assert "status: SERVFAIL" in answer, answer
        client.fail("journalctl -u coredns | grep '${house} .*trap.example'")
        # It is the rule that does it.
        rules = server.succeed("iptables -S knot-egress; iptables -S OUTPUT")
        server.succeed("iptables -I knot-egress -d ${house} -j ACCEPT")
        client.wait_until_succeeds(f"{dig}-b ${allowed} +short w2.trap.example | grep -x 198.51.100.11")
        # And a question that gets there is in the log.
        client.wait_until_succeeds("journalctl -u coredns | grep '${house} .*w2.trap.example'", timeout=10)
        server.succeed("systemctl restart knot-egress")
        server.wait_for_unit("knot-resolver.service")
        assert server.succeed("iptables -S knot-egress; iptables -S OUTPUT") == rules

    with subtest("when the rules cannot be made at first, Knot does not start without them, and starts once they are there"):
        server.succeed(
            "systemctl stop knot-resolver knot-egress; mkdir -p /run/systemd/system/knot-egress.service.d;"
            " printf '[Service]\nExecStartPre=/run/current-system/sw/bin/test -e /run/rules-work\n' >/run/systemd/system/knot-egress.service.d/fail.conf;"
            " systemctl daemon-reload; systemctl start --no-block knot-resolver"
        )
        server.wait_until_succeeds("[ $(systemctl show -P NRestarts knot-egress) -ge 2 ]", timeout=30)
        server.fail("systemctl is-active knot-resolver")
        server.succeed("touch /run/rules-work")
        server.wait_for_unit("knot-resolver.service")
        assert server.succeed("iptables -S knot-egress; iptables -S OUTPUT") == rules
        server.succeed("rm -r /run/systemd/system/knot-egress.service.d; systemctl daemon-reload")
        client.wait_until_succeeds(f"{dig}-b ${allowed} +short {check} | grep -x 192.0.2.53")

    with subtest("it answers after a reload and after its main process is killed"):
        server.succeed("systemctl reload knot-resolver.service")
        client.succeed(f"{dig}-b ${allowed} +short {check} | grep -x 192.0.2.53")
        server.succeed("systemctl kill -s KILL --kill-whom=main knot-resolver.service")
        client.wait_until_fails(f"{dig}-b ${allowed} +short {check} | grep -x 192.0.2.53")
        client.wait_until_succeeds(f"{dig}-b ${allowed} +short {check} | grep -x 192.0.2.53")
  '';
}
