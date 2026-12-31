# The DHCP pair and its move in VMs: today's two servers (`dns1`, `dns2`: only the trait `kea`), the two DHCP nodes
# (`dhcp1`, `dhcp2`), a client, and the network around them (`services`: router, DHCP relay, NetBox). CI runs it when
# something in it changed (scripts/flake-vm-tests.sh). To run it alone, on a machine with /dev/kvm:
#   nix build -L .#checks.x86_64-linux.dhcp .#checks.x86_64-linux.dhcp-move
# Two parts, which run at the same time: `names` (dhcp-names.py) and `move` (dhcp-move.py).
#
# It uses the real addresses, kea-base.json and static list. What differs: VLAN 50's leases last 40 seconds, so that some
# end during the test, and the test writes the secrets, since there is no OpenBao.
{
  pkgs,
  lib,
  modules, # every host's
  specialArgs,
  part,
}:
let
  addresses = import ../addresses.nix;

  common =
    { config, ... }:
    let
      inherit (config.mySystem.kea) ddns;
      base = lib.importJSON ../modules/kea/kea-base.json;
      names = if ddns then import ../modules/kea/ddns.nix { inherit lib; } base else base;
      short = lib.recursiveUpdate names {
        Dhcp4.subnet4 = map (
          s: if s.id == 50 then removeAttrs s [ "renew-timer" ] // { valid-lifetime = 40; } else s
        ) names.Dhcp4.subnet4;
      };
    in
    {
      imports = modules;
      environment.systemPackages = [
        pkgs.python3
        pkgs.dig
      ];
      systemd.services.kea-sync.environment = {
        NETBOX_URL = "http://${addresses.k8s-01}:8000";
        KEA_BASE = lib.mkForce "${pkgs.writeText "kea-base.json" (builtins.toJSON short)}";
      };
      system.switch.enable = true;
      documentation.enable = false;
      virtualisation = {
        cores = 2;
        memorySize = 1024;
      };
    };

  server =
    {
      name, # of the machine in addresses.nix
      number, # of the node, in the alphabetical order of their names: the test driver makes the MAC address from it
      slot,
    }:
    {
      imports = [ common ];
      networking.hostName = lib.mkForce name;
      mySystem = {
        traits = {
          server = true;
          nodeExporter = true;
          openbaoAgent = true;
          kea = true;
        };
        network.static = {
          macAddress = "52:54:00:12:01:0${toString number}";
          address = "${addresses.${name}.address}/24";
          gateway = "10.1.20.1";
        };
        kea = {
          interface = "eth1";
          inherit (addresses.${name}) address;
          keaAddress = addresses.${name}.kea;
          serverName = slot;
        };
      };
      system.stateVersion = "26.11";
    };

  # As the hosts are before the move (`idle`), after it (`moved`), and once names are on (without a specialisation).
  dhcpNode =
    args: partner: bind:
    { config, ... }:
    {
      imports = [
        (server args)
        (
          { config, ... }:
          {
            environment.etc."reboot-check-bind-peer".source = config.mySystem.autoReboot.checks.bind-peer;
          }
        )
      ];
      mySystem = {
        traits.dhcpNode = true;
        dhcpNode = { inherit partner; };
        bind.internal = bind;
        kea.ddns = lib.mkDefault true;
      };
      specialisation = {
        idle.configuration.mySystem.kea = {
          active = false;
          ddns = false;
        };
        moved.configuration.mySystem.kea.ddns = false;
      }
      // lib.optionalAttrs (bind.role == "primary") {
        # Once the first install is over.
        installed.configuration.mySystem.bind.internal.newZones = [ ];
      };
    };
in
pkgs.testers.runNixOSTest {
  name = "dhcp-${part}";
  node = {
    inherit specialArgs;
    pkgsReadOnly = false;
  };

  nodes.dhcp1 =
    dhcpNode
      {
        name = "dhcp-01";
        number = 2;
        slot = "dns-01";
      }
      "dhcp-02"
      {
        role = "primary";
        newZones = lib.mkDefault [
          "internal.greyrock.io"
          "1.10.in-addr.arpa"
          "255.255.10.in-addr.arpa"
        ];
        updaters = [
          "dhcp-01"
          "dhcp-02"
        ];
        secondaries = [ "dhcp-02" ];
      };
  nodes.dhcp2 = dhcpNode {
    name = "dhcp-02";
    number = 3;
    slot = "dns-02";
  } "dhcp-01" { role = "secondary"; };

  nodes.dns1 = {
    imports = [
      (server {
        name = "dns-01";
        number = 4;
        slot = "dns-01";
      })
    ];
    specialisation.idle.configuration.mySystem.kea.active = false;
  };
  nodes.dns2 = {
    imports = [
      (server {
        name = "dns-02";
        number = 5;
        slot = "dns-02";
      })
    ];
    specialisation.idle.configuration.mySystem.kea.active = false;
  };

  # Each device is a network namespace with a MAC address of its own (dhcp.py).
  nodes.client = {
    virtualisation.vlans = [
      1 # VLAN 20, where the servers are
      2 # VLAN 10
      3 # VLAN 50
    ];
    networking = {
      useDHCP = false;
      interfaces = lib.genAttrs [ "eth1" "eth2" "eth3" ] (_: {
        ipv4.addresses = lib.mkForce [ ];
      });
      firewall.enable = false;
    };
    environment.systemPackages = [ pkgs.busybox ];
    environment.etc."udhcpc.sh" = {
      mode = "0755";
      text = ''
        #!/bin/sh
        case "$1" in
          deconfig) ip addr flush dev "$interface" ;;
          bound | renew)
            ip addr flush dev "$interface"
            ip addr add "$ip/24" dev "$interface"
            [ -z "$router" ] || ip route replace default via "$router"
            echo "$1 $ip $lease $serverid ''${opt58:-none}" >>"/run/$interface.leases"
            ;;
        esac
      '';
    };
  };

  nodes.services = {
    virtualisation.vlans = [
      1
      2
      3
    ];
    networking = {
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
              "10.1.20.9" # nobody
            ]
        );
        eth2.ipv4.addresses = lib.mkForce [
          {
            address = "10.1.10.1";
            prefixLength = 24;
          }
        ];
        eth3.ipv4.addresses = lib.mkForce [
          {
            address = "10.1.50.1";
            prefixLength = 24;
          }
        ];
      };
    };
    boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
    environment.systemPackages = [
      pkgs.curl
      pkgs.iputils
      pkgs.openssl
      pkgs.python3
    ];
    # Five new clients that have waited ten seconds, sent to dhcp-02's Kea as the relay sends them.
    environment.etc."unanswered.py".text = ''
      import socket, struct
      s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
      s.bind(("10.1.10.1", 0))
      for n in range(1, 8):
          mac = bytes([2, 0, 0, 0, 9, n])
          head = struct.pack("!BBBBIHH4s4s4s4s", 1, 1, 6, 1, n, 10, 0, bytes(4), bytes(4), bytes(4), socket.inet_aton("10.1.10.1"))
          s.sendto(head + mac + bytes(202) + b"\x63\x82\x53\x63" + b"\x35\x01\x01\xff", ("${addresses.dns-02.kea}", 67))
    '';
    systemd.services.relay = {
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      serviceConfig.ExecStart = lib.concatStringsSep " " (
        [ "${lib.getExe pkgs.dnsmasq} -k --port=0 --conf-file=/dev/null" ]
        ++
          lib.concatMap
            (relay: [
              "--dhcp-relay=${relay},${addresses.dns-01.kea}"
              "--dhcp-relay=${relay},${addresses.dns-02.kea}"
            ])
            [
              "10.1.10.1"
              "10.1.50.1"
            ]
      );
    };
    systemd.services.netbox = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig.ExecStart = "${lib.getExe pkgs.python3} ${pkgs.writeText "netbox.py" ''
        import http.server, json
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                rows = json.load(open("/etc/netbox.json"))
                body = json.dumps({"count": len(rows), "next": None, "results": rows}).encode()
                self.send_response(200)
                self.end_headers()
                self.wfile.write(body)
        http.server.ThreadingHTTPServer(("", 8000), H).serve_forever()
      ''}";
    };
    environment.etc."netbox.json".text = builtins.toJSON (
      lib.mapAttrsToList
        (name: r: {
          address = "${r.address}/24";
          description = name;
          comments = "MAC ${r.mac}; DHCP server ${r.server}";
          dns_name = "${name}.internal.greyrock.io";
        })
        {
          server-a = {
            address = "10.1.20.50";
            mac = "02:00:00:00:20:50";
            server = "dhcp-vlan20";
          };
          desktop-a = {
            address = "10.1.10.50";
            mac = "02:00:00:00:10:50";
            server = "dhcp-vlan10";
          };
        }
    );
  };

  skipTypeCheck = true;
  testScript = ''
    COMMAND = "${../../scripts/kea-command.py}"
    COMPARE = "${../../scripts/compare-kea-leases.py}"
    STATIC = ${builtins.toJSON (import ../dns-static.nix { inherit addresses; })}
    ${builtins.readFile ./dhcp.py}
    ${builtins.readFile ./dhcp-${part}.py}
  '';
}
