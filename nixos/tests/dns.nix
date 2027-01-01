# The DNS nodes in VMs: two of them (`ns1` announces the shared address, `ns2` does not), the router they copy the internal
# zones from (`gateway`), a client in another VLAN, and the world around them (`outside`). CI runs it when something
# in it changed (scripts/flake-vm-tests.sh). To run it alone, on a machine with /dev/kvm:
#   nix build -L .#checks.x86_64-linux.dns
#
# `outside` is office-crs309 (BGP), the VPSs' Knot on both tunnel addresses with a VPS's own settings, Quad9 and
# Cloudflare over TLS, the cluster's BIND, the blocklists and VictoriaLogs. The public names are made up
# (public.example), since a VM has no internet.
#
# What differs from a host: the DNS node's Knot does not validate, because nothing here is signed; the blocklists are two
# short ones; and a copied zone may be refreshed every second, so that one can expire during the test.
# Not covered: what concerns the router alone (dhcp.nix), multipath, and the router's own BGP.
{
  pkgs,
  lib,
  modules, # every host's
  specialArgs,
  resolver, # a VPS, from nixosConfigurations
}:
let
  addresses = import ../addresses.nix;
  vps = [
    "10.254.53.2"
    "10.254.53.6"
  ];
  publicResolvers = [
    "9.9.9.9"
    "1.1.1.1"
  ];
  # Where the VPSs' Knot asks; it has no root servers here.
  authority = "192.0.2.1";
  lists = "http://lists.public.example:8001";

  certs =
    pkgs.runCommand "dns-test-certs"
      {
        nativeBuildInputs = [ pkgs.openssl ];
      }
      ''
        mkdir $out; cd $out
        openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj /CN=test-ca -keyout ca.key -out ca.crt
        sign() {
          openssl req -newkey rsa:2048 -nodes -subj /CN=$1 -keyout $1.key -out $1.csr
          printf "subjectAltName=$2" >ext
          openssl x509 -req -in $1.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 3650 -extfile ext -out $1.crt
        }
        sign right DNS:dns.quad9.net,DNS:cloudflare-dns.com
        sign wrong DNS:dns.example.org
        sign logs DNS:logs-insert.greyrock.io
      '';

  # The public internet. `which` tells who was asked.
  publicZone =
    which:
    pkgs.writeText "public.zone" ''
      $ORIGIN .
      $TTL 60
      @ IN SOA a.root. hostmaster.root. 1 900 60 2419200 60
      @ IN NS a.root.
      a.root. IN A ${authority}
      cloudflare.com. IN A 198.51.100.1
      example.com. IN A 198.51.100.2
      mask.icloud.com. IN A 198.51.100.20
      mask-h2.icloud.com. IN A 198.51.100.20
      mask-api.icloud.com. IN A 198.51.100.21
      _dns.resolver.arpa. IN TXT "public"
      _dns.resolver.arpa. IN SVCB 1 resolver.public.example. alpn=h2
      www.public.example. IN A 198.51.100.10
      short.public.example. 5 IN A 198.51.100.11
      short2.public.example. 5 IN A 198.51.100.11
      *.which.public.example. IN A ${which}
      servfail.public.example. IN A 198.51.100.12
      ads.public.example. IN A 198.51.100.13
      sub.ads.public.example. IN A 198.51.100.13
      adult.public.example. IN A 198.51.100.14
      evil.public.example. IN A 10.6.6.6
      home.plex.direct. IN A 10.6.6.7
      lists.public.example. IN A ${addresses.k8s-01}
      greyrock.io. IN MX 10 mail.public.example.
      public.greyrock.io. IN A 198.51.100.15
      both.greyrock.io. IN A 198.51.100.19
      voucher.greyrock.io. IN A 198.51.100.22
      *.fresh.greyrock.io. IN A 198.51.100.16
      servfail.greyrock.io. IN A 198.51.100.17
      ; As the public zone has them, so that an answer from here would show.
      app.greyrock.io. IN TXT "public"
      missing-target.greyrock.io. IN A 198.51.100.18
    '';

  # What the cluster's BIND has.
  clusterZone = pkgs.writeText "greyrock.io.zone" ''
    $TTL 300
    @ IN SOA bind-secondary.network.svc.cluster.local. hostmaster.greyrock.io. 100 900 60 2419200 60
    @ IN NS bind-secondary.network.svc.cluster.local.
    app IN A ${addresses.envoyInternal}
    both IN A ${addresses.envoyInternal}
    voucher IN A ${addresses.envoyInternal}
    x.voucher IN A ${addresses.envoyInternal}
    only-here IN A ${addresses.envoyInternal}
    alias IN CNAME app.greyrock.io.
    missing-target IN CNAME nobody.greyrock.io.
  '';

  secrets = import ./dns-secrets.nix {
    inherit pkgs lib;
    secondaries = [
      "ns-01"
      "ns-02"
    ];
    reservations.first = { };
  };

  common = {
    imports = modules;
    environment.systemPackages = [ pkgs.dig ];
    documentation = {
      enable = false;
      man.enable = false;
    };
    virtualisation = {
      cores = 2;
      memorySize = 1536;
    };
    mySystem.traits = {
      server = true;
      nodeExporter = true;
    };
    system.stateVersion = "26.11";
  };

  dnsNode =
    {
      name, # of the machine in addresses.nix
      number, # of the node, in the alphabetical order of their names: the test driver makes the MAC address from it
      peer,
    }:
    { config, ... }:
    {
      imports = [
        common
        (secrets.host name "first")
      ];
      # Vector does not start when its buffer could fill the disk.
      virtualisation.diskSize = 4096;
      networking.hostName = lib.mkForce name;
      mySystem = {
        traits.dnsNode = true;
        network.static = {
          macAddress = "52:54:00:12:01:0${toString number}";
          address = "${addresses.${name}.address}/24";
          gateway = "10.1.20.1";
        };
        dnsNode = {
          inherit (addresses.${name}) address;
          peers = [ peer ];
        };
      };
      security.pki.certificateFiles = [ "${certs}/ca.crt" ];
      services.knot-resolver.settings.forward = lib.mkForce (
        map (
          rule: lib.recursiveUpdate rule { options.dnssec = false; }
        ) config.mySystem.knot.settings.forward or [ ]
      );
      services.blocky.settings.blocking.denylists = lib.mkForce {
        filtered = [ "${lists}/filtered.txt" ];
        guest = [ "${lists}/guest.txt" ];
      };
      services.bind.extraOptions = "min-refresh-time 1;";
      environment.etc."reboot-check-dns-node".source =
        config.mySystem.autoReboot.checks.dns-node or "/bin/false";
    };
in
pkgs.testers.runNixOSTest {
  name = "dns";
  node = {
    inherit specialArgs;
    pkgsReadOnly = false;
  };

  nodes.ns1 = {
    imports = [
      (dnsNode {
        name = "ns-01";
        number = 3;
        peer = "ns-02";
      })
    ];
    mySystem.dnsNode.announce = true;
    # So that the test sees what the switch sends, which the node does not use.
    services.frr.config = lib.mkAfter ''
      router bgp 64517
       address-family ipv4 unicast
        neighbor 10.1.20.1 soft-reconfiguration inbound
       exit-address-family
    '';
  };
  nodes.ns2 = dnsNode {
    name = "ns-02";
    number = 4;
    peer = "ns-01";
  };

  nodes.gateway = {
    imports = [
      common
      (secrets.host "gateway" "first")
    ];
    virtualisation.vlans = [ 3 ];
    networking.hostName = lib.mkForce "gateway";
    systemd.network.networks."10-transit" = {
      matchConfig.Name = "eth1";
      address = [ "${addresses.gateway.address}/30" ];
      routes = [
        {
          Destination = "10.1.20.0/24";
          Gateway = addresses.officeCrs309;
        }
      ];
    };
    mySystem = {
      # Of the router only its BIND.
      bind.enable = true;
      bind.address = addresses.gateway.address;
      bind.internal = {
        role = "primary";
        newZones = [
          "internal.greyrock.io"
          "1.10.in-addr.arpa"
          "255.255.10.in-addr.arpa"
        ];
        secondaries = [
          "ns-01"
          "ns-02"
        ];
      };
    };
  };

  # In VLAN 50, and in the guest network.
  nodes.client = {
    virtualisation.vlans = [ 2 ];
    networking = {
      useDHCP = false;
      interfaces.eth1.ipv4.addresses = lib.mkForce [
        {
          address = "10.1.50.5";
          prefixLength = 24;
        }
        {
          address = "192.168.23.5";
          prefixLength = 24;
        }
      ];
      defaultGateway = "10.1.50.1";
      firewall.enable = false;
    };
    environment.systemPackages = [
      pkgs.dig
      pkgs.curl
    ];
  };

  nodes.outside =
    { config, ... }:
    {
      imports = [ ../modules/knot-resolver.nix ];
      virtualisation = {
        vlans = [
          1
          2
          3
        ];
        cores = 2;
        memorySize = 1536;
      };
      boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
      networking = {
        useDHCP = false;
        firewall.enable = false;
        interfaces = {
          eth1.ipv4.addresses = lib.mkForce (
            map
              (address: {
                inherit address;
                prefixLength = 24;
              })
              [
                "10.1.20.1"
                addresses.k8s-01
                "10.1.20.9" # a server
              ]
          );
          eth2.ipv4.addresses = lib.mkForce [
            {
              address = "10.1.50.1";
              prefixLength = 24;
            }
            {
              address = "192.168.23.1";
              prefixLength = 24;
            }
          ];
          eth3.ipv4.addresses = lib.mkForce [
            {
              address = addresses.officeCrs309;
              prefixLength = 30;
            }
          ];
          lo.ipv4.addresses =
            map
              (address: {
                inherit address;
                prefixLength = 32;
              })
              (
                vps
                ++ publicResolvers
                ++ addresses.clusterDns
                ++ [
                  authority
                  addresses.envoyInternal
                ]
              );
        };
      };
      environment.systemPackages = [
        pkgs.dig
        pkgs.iptables
      ];

      # A VPS's settings, without the list of clients that may ask it (ns-01 joins it in step 5, task 2, the other two in step 8).
      mySystem.knot = {
        enable = true;
        settings = removeAttrs resolver.config.mySystem.knot.settings [ "views" ] // {
          network = {
            do-ipv6 = false;
            listen = map (address: {
              interface = address;
              port = 53;
              freebind = true;
            }) vps;
          };
          forward = [
            {
              subtree = ".";
              servers = [ authority ];
              options.dnssec = false;
            }
          ];
        };
      };

      services.coredns = {
        enable = true;
        config = ''
          .:53 {
            bind ${authority}
            log
            template ANY ANY servfail.public.example servfail.greyrock.io {
              rcode SERVFAIL
            }
            file ${publicZone "198.51.100.2"} .
          }
          tls://.:853 {
            bind ${toString publicResolvers}
            log . "fallback {name} {type}"
            tls /run/dot/tls.crt /run/dot/tls.key
            file ${publicZone "198.51.100.3"} .
          }
        '';
      };
      systemd.services.coredns = {
        serviceConfig = {
          ExecStartPre = "+${pkgs.writeShellScript "dot-certificate" ''
            [ -e /run/dot/tls.crt ] || install -D -m 0644 ${certs}/right.crt /run/dot/tls.crt
            [ -e /run/dot/tls.key ] || install -D -m 0644 ${certs}/right.key /run/dot/tls.key
          ''}";
        };
      };
      environment.etc."wrong-certificate".source = certs;

      # What the nodes ask the VPSs, for the names that must not leave the house.
      systemd.services.asked = {
        wantedBy = [ "multi-user.target" ];
        before = [ "knot-resolver.service" ];
        serviceConfig = {
          ExecStart = "${lib.getExe pkgs.tcpdump} -l -n -i any dst port 53 and (${
            lib.concatMapStringsSep " or " (a: "dst host ${a}") vps
          })";
          StandardOutput = "append:/var/log/asked";
        };
      };

      # The cluster's BIND as a node sees it: one address, and no recursion.
      services.bind = {
        enable = true;
        ipv4Only = true;
        directory = "/var/lib/named";
        listenOn = addresses.clusterDns;
        listenOnIpv6 = [ "none" ];
        forwarders = [ ];
        extraOptions = ''
          recursion no;
          allow-transfer { none; };
        '';
        zones."greyrock.io" = {
          master = true;
          file = clusterZone;
        };
      };
      # For the test, to put another one in its place.
      environment.etc."greyrock.io.zone".source = clusterZone;
      networking.resolvconf.useLocalResolver = false;
      services.frr = {
        bgpd.enable = true;
        config = ''
          router bgp 64516
           bgp router-id 10.1.20.1
           no bgp ebgp-requires-policy
           no bgp network import-check
           neighbor ${addresses.ns-01.address} remote-as 64517
           address-family ipv4 unicast
            network 203.0.113.0/24
           exit-address-family
        '';
      };

      # HaGeZi's format: a line covers the name and everything below it.
      systemd.services.lists = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${lib.getExe pkgs.python3} -m http.server 8001 -d /run/lists";
        preStart = ''
          mkdir -p /run/lists
          [ -e /run/lists/filtered.txt ] || printf '*.ads.public.example\n*.doubleclick.net\n*.mask-api.icloud.com\n' >/run/lists/filtered.txt
          echo '*.adult.public.example' >/run/lists/guest.txt
        '';
      };

      # Writes down every line it is sent, with the path it came to.
      systemd.services.victorialogs = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${lib.getExe pkgs.python3} ${pkgs.writeText "victorialogs.py" ''
          import gzip, http.server, ssl, threading
          lock = threading.Lock()
          class H(http.server.BaseHTTPRequestHandler):
              protocol_version = "HTTP/1.1"
              def do_POST(self):
                  body = self.rfile.read(int(self.headers["Content-Length"]))
                  if self.headers.get("Content-Encoding") == "gzip":
                      body = gzip.decompress(body)
                  # Vector sends several at once.
                  with lock, open("/var/log/insert.jsonl", "ab") as f:
                      f.write(body.rstrip(b"\n") + b"\n")
                  with open("/var/log/insert.paths", "a") as f:
                      f.write(self.path + "\n")
                  self.send_response(200)
                  self.send_header("Content-Length", "0")
                  self.end_headers()
          server = http.server.ThreadingHTTPServer(("", 443), H)
          context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
          context.load_cert_chain("${certs}/logs.crt", "${certs}/logs.key")
          server.socket = context.wrap_socket(server.socket, server_side=True)
          server.serve_forever()
        ''}";
      };
    };

  skipTypeCheck = true;
  testScript = ''
    SHARED = "${addresses.dnsShared}"
    KEYS = ${builtins.toJSON secrets.keys}
    ${builtins.readFile ./dns.py}
  '';
}
