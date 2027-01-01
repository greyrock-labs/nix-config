# The DNS nodes in VMs: two of them (`dns3` announces the shared address, `dns2` does not), the DHCP node they copy the
# internal zones from (`dhcp1`), a client in another VLAN, and the world around them (`outside`). CI runs it when something
# in it changed (scripts/flake-vm-tests.sh). To run it alone, on a machine with /dev/kvm:
#   nix build -L .#checks.x86_64-linux.dns
#
# `outside` is the router (BGP, DHCP relay), the VPSs' Knot on both tunnel addresses with a VPS's own settings, Quad9 and
# Cloudflare over TLS, the cluster's BIND, NetBox, the blocklists and VictoriaLogs. The public names are made up
# (public.example), since a VM has no internet.
#
# What differs from a host: the DNS node's Knot does not validate, because nothing here is signed; the blocklists are two
# short ones; and the test writes the keys, since there is no OpenBao.
# Not covered: what concerns the DHCP nodes alone (dhcp.nix), multipath, and the router's own BGP.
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
      *.fresh.greyrock.io. IN A 198.51.100.16
      servfail.greyrock.io. IN A 198.51.100.17
      ; As the public zone has them, so that an answer from here would show.
      app.greyrock.io. IN TXT "public"
      missing-target.greyrock.io. IN A 198.51.100.18
    '';

  # Port and key of every key a node has (dns.py has the secrets).
  keyConfig = name: secret: ''key "${name}" { algorithm hmac-sha256; secret "${secret}"; };'' + "\n";
  clusterKeys = {
    cluster-dns-03 = "Y2x1c3Rlci1kbnMtMDMtMDEyMzQ1Njc4OWFiY2RlZmc=";
    cluster-dns-02 = "Y2x1c3Rlci1kbnMtMDItMDEyMzQ1Njc4OWFiY2RlZmc=";
  };

  common = {
    imports = modules;
    environment.systemPackages = [ pkgs.dig ];
    documentation.enable = false;
    virtualisation = {
      cores = 2;
      memorySize = 1536;
    };
    mySystem.traits = {
      server = true;
      nodeExporter = true;
      openbaoAgent = true;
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
      imports = [ common ];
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

  nodes.dns3 = {
    imports = [
      (dnsNode {
        name = "dns-03";
        number = 4;
        peer = "dns-02";
      })
    ];
    mySystem.dnsNode.announce = true;
  };
  nodes.dns2 = dnsNode {
    name = "dns-02";
    number = 3;
    peer = "dns-03";
  };

  nodes.dhcp1 = {
    imports = [ common ];
    networking.hostName = lib.mkForce "dhcp-01";
    mySystem = {
      traits.dhcpNode = true;
      dhcpNode.partner = "dhcp-02";
      network.static = {
        macAddress = "52:54:00:12:01:02";
        address = "${addresses.dhcp-01.address}/24";
        gateway = "10.1.20.1";
      };
      kea = {
        interface = "eth1";
        inherit (addresses.dhcp-01) address;
        keaAddress = addresses.dhcp-01.kea;
        serverName = "dns-01";
        ddns = true;
      };
      bind.internal = {
        role = "primary";
        newZones = [
          "internal.greyrock.io"
          "1.10.in-addr.arpa"
          "255.255.10.in-addr.arpa"
        ];
        updaters = [ "dhcp-01" ];
        secondaries = [
          "dns-02"
          "dns-03"
        ];
      };
    };
    systemd.services.kea-sync.environment.NETBOX_URL = "http://${addresses.k8s-01}:8000";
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
      pkgs.busybox
      pkgs.dig
      pkgs.curl
    ];
    environment.etc."udhcpc.sh" = {
      mode = "0755";
      text = ''
        #!/bin/sh
        [ "$1" != bound ] || echo "$ip" >/run/lease
      '';
    };
  };

  nodes.outside =
    { config, ... }:
    {
      imports = [ ../modules/knot-resolver.nix ];
      virtualisation = {
        vlans = [
          1
          2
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
                addresses.k8s-01 # first, so that the cluster's notifications leave from it
                "10.1.20.1"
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
                  addresses.nasServices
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

      # The cluster's BIND as a node sees it: greyrock.io at two addresses, a key per node, and a notification that comes
      # from a cluster node's address.
      services.bind = {
        enable = true;
        ipv4Only = true;
        directory = "/var/lib/named";
        listenOn = addresses.clusterDns;
        listenOnIpv6 = [ "none" ];
        forwarders = [ ];
        extraOptions = ''
          recursion no;
          notify explicit;
          notify-source ${addresses.k8s-01};
          allow-transfer { none; };
        '';
        extraConfig = lib.concatStrings (lib.mapAttrsToList keyConfig clusterKeys);
        zones."greyrock.io" = {
          master = true;
          file = "/var/lib/named/greyrock.io.zone";
          slaves = map (k: ''key "${k}"'') (lib.attrNames clusterKeys);
          extraConfig = ''
            masterfile-format text;
            update-policy local;
            also-notify {
              ${addresses.dns-03.address} port 5301 key "cluster-dns-03";
              ${addresses.dns-02.address} port 5301 key "cluster-dns-02";
            };
          '';
        };
        checkConfig = false;
      };
      networking.resolvconf.useLocalResolver = false;
      systemd.services.bind.preStart =
        let
          zone = pkgs.writeText "greyrock.io.zone" ''
            $TTL 300
            @ IN SOA bind-secondary.network.svc.cluster.local. hostmaster.greyrock.io. 100 900 60 2419200 60
            @ IN NS bind-secondary.network.svc.cluster.local.
            app IN A ${addresses.envoyInternal}
            bao IN A ${addresses.nasServices}
            logs-insert IN A ${addresses.k8s-01}
            to-internal IN CNAME util-01.internal.greyrock.io.
            to-public IN CNAME www.public.example.
            to-fallback IN CNAME alias.which.public.example.
            to-one2 IN CNAME alias2.which.public.example.
            to-one6 IN CNAME alias6.which.public.example.
            to-short IN CNAME short.public.example.
            missing-target IN CNAME nobody.internal.greyrock.io.
          '';
        in
        ''
          [ -e /var/lib/named/greyrock.io.zone ] || cp --no-preserve=mode ${zone} /var/lib/named/greyrock.io.zone
        '';

      services.frr = {
        bgpd.enable = true;
        config = ''
          router bgp 64516
           bgp router-id 10.1.20.1
           no bgp ebgp-requires-policy
           neighbor ${addresses.dns-03.address} remote-as 64517
        '';
      };

      systemd.services.relay = {
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        serviceConfig.ExecStart = "${lib.getExe pkgs.dnsmasq} -k --port=0 --conf-file=/dev/null --dhcp-relay=10.1.50.1,${addresses.dhcp-01.kea}";
      };

      systemd.services.netbox = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${lib.getExe pkgs.python3} ${pkgs.writeText "netbox.py" ''
          import http.server, json
          ROWS = [{
              "address": "10.1.20.50/24", "description": "server-a", "dns_name": "server-a.internal.greyrock.io",
              "comments": "MAC 02:00:00:00:20:50; DHCP server dhcp-vlan20",
          }]
          class H(http.server.BaseHTTPRequestHandler):
              def do_GET(self):
                  self.send_response(200)
                  self.end_headers()
                  self.wfile.write(json.dumps({"count": len(ROWS), "next": None, "results": ROWS}).encode())
          http.server.ThreadingHTTPServer(("", 8000), H).serve_forever()
        ''}";
      };

      # HaGeZi's format: a line covers the name and everything below it.
      systemd.services.lists = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${lib.getExe pkgs.python3} -m http.server 8001 -d ${
          pkgs.linkFarm "lists" {
            "filtered.txt" = pkgs.writeText "filtered" "*.ads.public.example\n";
            "guest.txt" = pkgs.writeText "guest" "*.adult.public.example\n";
          }
        }";
      };

      # Writes down every line it is sent, with the path it came to.
      systemd.services.victorialogs = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${lib.getExe pkgs.python3} ${pkgs.writeText "victorialogs.py" ''
          import gzip, http.server, ssl
          class H(http.server.BaseHTTPRequestHandler):
              protocol_version = "HTTP/1.1"
              def do_POST(self):
                  body = self.rfile.read(int(self.headers["Content-Length"]))
                  if self.headers.get("Content-Encoding") == "gzip":
                      body = gzip.decompress(body)
                  with open("/var/log/insert.jsonl", "ab") as f:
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
    CLUSTER_KEYS = ${builtins.toJSON clusterKeys}
    ${builtins.readFile ./dns.py}
  '';
}
