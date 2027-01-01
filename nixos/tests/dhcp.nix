# DHCP, the names of the house and network boot on the router (`gateway`), from Kea's move on: the two servers of before
# (`dns1`, `dns2`), office-crs309 with its DHCP relays (`switch`), a DNS node's copy of the zones (`ns1`), devices (`client`)
# and a machine without a disk (`bare`). CI runs it when something in it changed (scripts/flake-vm-tests.sh). To run it
# alone, on a machine with /dev/kvm:
#   nix build -L .#checks.x86_64-linux.dhcp
#
# It uses the real addresses, kea-base.json and static list, and sops files with made-up devices. What differs: VLAN 50's
# leases last 40 seconds, so that some end during the test, and the installer has a key of the test's.
# Not covered: the router's own firewall, and VLANs on a trunk (step 3 of docs/servers/dns-redesign-plan.md).
{
  pkgs,
  lib,
  modules, # every host's
  specialArgs,
}:
let
  addresses = import ../addresses.nix;
  staticNames = import ../dns-static.nix { inherit addresses; };

  # VLANs of the test driver.
  vlan20 = 1;
  vlan10 = 2;
  vlan50 = 3;
  transit = 4;
  guest = 5;

  sshKeys = import (pkgs.path + "/nixos/tests/ssh-keys.nix") pkgs;

  reservations = {
    "10".desktop-a = {
      mac = "02:00:00:00:10:50";
      address = "10.1.10.50";
    };
    "20".server-a = {
      mac = "02:00:00:00:20:50";
      address = "10.1.20.50";
    };
    "4000".visitor = {
      mac = "02:00:00:00:40:50";
      address = "192.168.23.50";
    };
  };
  changed = lib.recursiveUpdate reservations {
    "10".printer = {
      mac = "02:00:00:00:10:51";
      address = "10.1.10.51";
      dns = [ "10.1.25.22" ];
    };
  };

  secrets = import ./dns-secrets.nix {
    inherit pkgs lib;
    secondaries = [ "ns-01" ];
    reservations = {
      first = reservations;
      inherit changed;
    };
  };

  common = {
    imports = modules;
    environment.systemPackages = [
      pkgs.python3
      pkgs.dig
    ];
    mySystem.traits = {
      server = true;
      nodeExporter = true;
    };
    system.switch.enable = true;
    documentation = {
      enable = false;
      man.enable = false;
    };
    virtualisation = {
      cores = 2;
      memorySize = 1024;
    };
    system.stateVersion = "26.11";
  };

  # A server of today, as it is once Kea has left it. `serving` is before that.
  oldServer =
    name: number:
    { ... }:
    {
      imports = [ common ];
      virtualisation.vlans = [ vlan20 ];
      networking.hostName = lib.mkForce name;
      mySystem = {
        traits = {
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
          serverName = name;
          active = lib.mkDefault false;
        };
      };
      systemd.services.kea-sync.environment.NETBOX_URL = "http://${addresses.k8s-01}:8000";
      specialisation.serving.configuration.mySystem.kea.active = true;
    };

  addressOn = address: {
    networkConfig.ConfigureWithoutCarrier = true;
    address = [ address ];
  };
in
pkgs.testers.runNixOSTest {
  name = "dhcp";
  node = {
    inherit specialArgs;
    pkgsReadOnly = false;
  };

  nodes.gateway =
    { config, ... }:
    {
      imports = [
        common
        (secrets.host "gateway" "first")
      ];
      virtualisation.vlans = [
        transit
        vlan50
        guest
      ];
      networking.hostName = lib.mkForce "gateway";
      boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
      systemd.network.networks = {
        "10-transit" = lib.recursiveUpdate (addressOn "${addresses.gateway.address}/30") {
          matchConfig.Name = "eth1";
          routes =
            map
              (network: {
                Destination = network;
                Gateway = addresses.officeCrs309;
              })
              [
                "10.1.10.0/24"
                "10.1.20.0/24"
              ];
        };
        "10-vlan50" = addressOn "10.1.50.1/24" // {
          matchConfig.Name = "eth2";
        };
        "10-guest" = addressOn "192.168.23.1/24" // {
          matchConfig.Name = "eth3";
        };
      };
      mySystem = {
        traits = {
          dhcpNode = true;
          matchbox = true;
        };
        dhcpNode = {
          interfaces = {
            "50" = "eth2";
            "4000" = "eth3";
          };
          relayInterface = "eth1";
          ddns = true;
        };
        bind.internal = {
          newZones = lib.mkDefault [
            "internal.greyrock.io"
            "1.10.in-addr.arpa"
            "255.255.10.in-addr.arpa"
          ];
          secondaries = [ "ns-01" ];
        };
        matchbox.installerModules = [
          {
            users.users.root.openssh.authorizedKeys.keys = [ sshKeys.snakeOilPublicKey ];
            boot.kernelParams = [ "console=ttyS0" ];
          }
        ];
      };
      systemd.services.kea-config.environment.BASE = lib.mkForce "${pkgs.runCommand "kea-base.json"
        { nativeBuildInputs = [ pkgs.jq ]; }
        ''
          jq '(.Dhcp4.subnet4[] | select(.id == 50)) |= (del(."renew-timer") | ."valid-lifetime" = 40)' \
            ${config.mySystem.dhcpNode.keaBase} >$out
        ''
      }";
      # The leases of the old pair come before its very first start.
      systemd.services.kea-dhcp4-server.unitConfig.ConditionPathExists = "/root/leases-are-here";
      # A hook with a setting it does not know, which Kea notices only when it loads the hook.
      environment.etc."bad-hook.json".source =
        pkgs.runCommand "bad-hook.json" { nativeBuildInputs = [ pkgs.jq ]; }
          ''
            jq '(.Dhcp4."hooks-libraries"[] | select(.library == "libdhcp_ping_check.so")).parameters."no-such-thing" = 1' \
              ${config.mySystem.dhcpNode.keaBase} >$out
          '';
      specialisation = {
        # Once the first install is over.
        installed.configuration.mySystem.bind.internal.newZones = [ ];
        changed.configuration.mySystem = {
          bind.internal.newZones = [ ];
          sops.directory = secrets.directory "changed";
        };
      };
    };

  # Of a DNS node only BIND.
  nodes.ns1 = {
    imports = [
      common
      (secrets.host "ns-01" "first")
    ];
    virtualisation.vlans = [ vlan20 ];
    networking.hostName = lib.mkForce "ns-01";
    mySystem = {
      network.static = {
        macAddress = "52:54:00:12:01:06";
        address = "${addresses.ns-01.address}/24";
        gateway = "10.1.20.1";
      };
      bind = {
        enable = true;
        inherit (addresses.ns-01) address;
        internal.role = "secondary";
      };
    };
  };

  nodes.dns1 = oldServer "dns-01" 3;
  nodes.dns2 = oldServer "dns-02" 4;

  # Each device is a network namespace with a MAC address of its own (dhcp.py).
  nodes.client = {
    virtualisation.vlans = [
      vlan20
      vlan10
      vlan50
      guest
    ];
    networking = {
      useDHCP = false;
      interfaces = lib.genAttrs [ "eth1" "eth2" "eth3" "eth4" ] (_: {
        ipv4.addresses = lib.mkForce [ ];
      });
      firewall.enable = false;
    };
    environment.systemPackages = [
      pkgs.busybox
      pkgs.curl
    ];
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
            echo "$ip $lease $serverid ''${opt58:-none} ''${dns%% *} ''${siaddr:-none} ''${boot_file:-none}" >>"/run/$interface.leases"
            ;;
        esac
      '';
    };
  };

  # A firmware that finds no disk and boots from the network.
  nodes.bare.virtualisation = {
    vlans = [ vlan20 ];
    memorySize = 4096;
    cores = 2;
    directBoot.enable = false;
    useEFIBoot = true;
    # Without the test driver's own card, which the firmware would try first, for minutes.
    qemu.networkingOptions = lib.mkForce [ ];
    useDefaultFilesystems = false;
    diskImage = null;
    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
    };
  };

  nodes.switch = {
    virtualisation.vlans = [
      vlan20
      vlan10
      transit
    ];
    boot.kernel.sysctl."net.ipv4.ip_forward" = 1;
    networking = {
      firewall.enable = false;
      useDHCP = false;
      defaultGateway = addresses.gateway.address;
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
            address = addresses.officeCrs309;
            prefixLength = 30;
          }
        ];
      };
    };
    environment.systemPackages = [
      pkgs.curl
      pkgs.dig
      pkgs.openssh
      pkgs.python3
    ];
    environment.etc."ssh-key" = {
      source = sshKeys.snakeOilPrivateKey;
      mode = "0400";
    };
    # Before the move VLAN 10's, after it both.
    systemd.services =
      lib.mapAttrs
        (_: relays: {
          serviceConfig.ExecStart = "${lib.getExe pkgs.dnsmasq} -k --port=0 --conf-file=/dev/null ${
            lib.concatMapStringsSep " " (r: "--dhcp-relay=${r}") relays
          }";
        })
        {
          relay-old = [
            "10.1.10.1,${addresses.dns-01.kea}"
            "10.1.10.1,${addresses.dns-02.kea}"
          ];
          relay = [
            "10.1.10.1,${addresses.gateway.address}"
            "10.1.20.1,${addresses.gateway.address}"
          ];
        }
      // {
        netbox = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig.ExecStart = "${lib.getExe pkgs.python3} ${pkgs.writeText "netbox.py" ''
            import http.server
            class H(http.server.BaseHTTPRequestHandler):
                def do_GET(self):
                    self.send_response(200)
                    self.end_headers()
                    self.wfile.write(open("/etc/netbox.json", "rb").read())
            http.server.ThreadingHTTPServer(("", 8000), H).serve_forever()
          ''}";
        };
      };
    environment.etc."netbox.json".text =
      let
        # As in NetBox today: without it the old pair gives .6 to the first who asks, which the router's pool lacks.
        old = lib.recursiveUpdate reservations {
          "10".bambuddy = {
            mac = "02:00:00:00:10:06";
            address = "10.1.10.6";
          };
        };
        rows = lib.concatLists (
          lib.mapAttrsToList (
            network:
            lib.mapAttrsToList (
              name: r: {
                address = "${r.address}/24";
                description = name;
                comments = "MAC ${r.mac}; DHCP server dhcp-vlan${network}";
                dns_name = "${name}.internal.greyrock.io";
              }
            )
          ) old
        );
      in
      builtins.toJSON {
        count = lib.length rows;
        next = null;
        results = rows;
      };
  };

  skipTypeCheck = true;
  testScript = ''
    COMMAND = "${../../scripts/kea-command.py}"
    COMPARE = "${../../scripts/compare-kea-leases.py}"
    STATIC = ${builtins.toJSON staticNames}
    KEA_KEY = "${secrets.keys.kea-gateway}"
    ${builtins.readFile ./dhcp.py}
  '';
}
