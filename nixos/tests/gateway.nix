# The router (`gateway`) between a provider with two of the VPSs (`provider`) and the rest of the house (`house`): office-crs309
# with VLANs 10 and 20 and the cluster's and the NAS's BGP behind it, and a device in every other VLAN, each a network
# namespace. CI runs it when something in it changed (scripts/flake-vm-tests.sh). To run it alone, on a machine with /dev/kvm:
#   nix build -L .#checks.x86_64-linux.gateway
#
# It uses the router's real networks, rules and addresses. What differs: the MAC addresses, the tunnels' keys, and the
# provider's addresses, which are from the ranges for documentation.
# Not covered: the speed, DHCP and names (the test `dhcp`), and the hardware.
{
  pkgs,
  lib,
  modules, # every host's
  specialArgs,
}:
let
  # VLANs of the test driver, which are the cables.
  trunk = 1;
  wan = 2;
  rescue = 3;
  mac = cable: node: "52:54:00:12:0${toString cable}:0${toString node}";
  providerMac = "02:00:00:00:53:01";
  switchDuid = "00:03:00:01:02:00:00:00:53:02";

  secrets = import ./dns-secrets.nix {
    inherit pkgs lib;
    secondaries = [ "ns-01" ];
    reservations.first = { };
  };
  zones = import ../modules/bind/internal-zones.nix;
  allZones = [ zones.internal ] ++ zones.reverse;
  # BIND of a DNS node that has the zones from before the router was installed again. The module that makes the real one is in the
  # test `dhcp`; here it is about the router's firewall.
  dnsNode = pkgs.writeText "named.conf" ''
    options {
      directory "/run/dns-node";
      pid-file none;
      session-keyfile none;
      listen-on port 5301 { any; };
      listen-on-v6 { none; };
      recursion no;
      dnssec-validation no;
    };
    controls { };
    key "transfer-ns-01" { algorithm hmac-sha256; secret "${secrets.keys.transfer-ns-01}"; };
    ${lib.concatMapStrings (zone: ''
      zone "${zone}" {
        type secondary;
        file "${zone}.zone";
        masterfile-format text;
        primaries { 10.255.0.1 port 5301 key "transfer-ns-01"; };
        allow-transfer { key "transfer-ns-01"; };
        allow-notify { key "transfer-ns-01"; };
      };
    '') allZones}
  '';
  oldZones = pkgs.linkFarm "old-zones" (
    map (zone: {
      name = "${zone}.zone";
      path = pkgs.writeText "${zone}.zone" ''
        $TTL 300
        @ IN SOA gateway.internal.greyrock.io. hostmaster.greyrock.io. 4711 900 60 2419200 60
        @ IN NS gateway.internal.greyrock.io.
        ${lib.optionalString (zone == zones.internal) "gateway IN A 10.255.0.1\nold-device IN A 10.1.10.77"}
      '';
    }) allZones
  );

  # Made for the test.
  keys = pkgs.runCommand "gateway-test-keys" { nativeBuildInputs = [ pkgs.wireguard-tools ]; } ''
    mkdir $out; cd $out
    for n in public-edge resolver-01 resolver-02 fluxer; do
      for side in router vps; do
        printf '%s' "$side-$n" | sha256sum | cut -c1-64 | ${pkgs.xxd}/bin/xxd -r -p | base64 >$side-$n.key
        wg pubkey <$side-$n.key | tr -d '\n' >$side-$n.pub
      done
    done
  '';

  # The VPSs' halves of them, written out: read from `keys`, they would have to be built to evaluate the test, and CI evaluates first.
  tunnelPeers = {
    public-edge = "5IF7nYNpqnUSKjp87+p5Y1UYOfjsw7tmM+PA+0zyQAU=";
    resolver-01 = "UT5zeIfXuj+NQosGnaRA8DUZ/y+/5DBzWuYSZtMa7FU=";
    resolver-02 = "X7zQyNUFKNBKexx37ggKgxe07wMYwRP0216FDo8JyDQ=";
    fluxer = "Vm8zlgFT1KDfOkY8Qa8JrAaZCmK9c+W6ziz1LHlNkWw=";
  };

  common = {
    environment.systemPackages = [
      pkgs.python3
      pkgs.jq
      pkgs.iproute2
      pkgs.iputils
      pkgs.wireguard-tools
      pkgs.busybox
      pkgs.tcpdump
      pkgs.bird3
      pkgs.dnsmasq
      pkgs.ndisc6
      pkgs.dig
    ];
    environment.etc."net.py".source = ./gateway-net.py;
    documentation.enable = false;
    virtualisation.cores = 2;
    virtualisation.memorySize = 1536;
    system.stateVersion = "26.11";
  };
  plain = {
    networking = {
      useNetworkd = true;
      useDHCP = false;
      firewall.enable = false;
    };
    services.resolved.enable = false;
    boot.kernel.sysctl = {
      "net.ipv4.conf.all.forwarding" = 1;
      "net.ipv6.conf.all.forwarding" = 1;
      "net.ipv4.conf.all.rp_filter" = 0;
      "net.ipv4.conf.default.rp_filter" = 0;
    };
  };
in
pkgs.testers.runNixOSTest {
  name = "gateway";
  node = {
    inherit specialArgs;
    pkgsReadOnly = false;
  };

  nodes.gateway = {
    imports = modules ++ [
      common
      (secrets.host "gateway" "first")
    ];
    virtualisation.vlans = [
      trunk
      wan
      rescue
    ];
    networking.hostName = lib.mkForce "gateway";
    # Room for the log's buffer.
    virtualisation.diskSize = 8192;
    # A real boot loader, so that the undo's restart shows which system it chose.
    virtualisation.useBootLoader = true;
    virtualisation.useEFIBoot = true;
    boot.loader.systemd-boot.enable = true;
    boot.loader.timeout = 0;
    # The test driver gives every node an address on each of its networks.
    networking.interfaces = lib.genAttrs [ "eth1" "eth2" "eth3" ] (_: {
      ipv4.addresses = lib.mkForce [ ];
      ipv6.addresses = lib.mkForce [ ];
    });
    system.switch.enable = true;
    mySystem = {
      traits = {
        server = true;
        sshServer = true;
        nodeExporter = true;
        gateway = true;
      };
      # No zone may start empty, as after the first install.
      bind = {
        enable = true;
        address = "10.255.0.1";
        internal = {
          role = "primary";
          secondaries = [ "ns-01" ];
        };
      };
      gateway = {
        ports = {
          trunk = mac trunk 1;
          wan = mac wan 1;
          rescue = mac rescue 1;
        };
        provider = {
          macAddress = providerMac;
          iaid = 7;
        };
        dhcpRelay = true;
        undo = {
          enable = true;
          deadline = 60;
          settle = 40;
        };
        inherit switchDuid;
        shaping = {
          enable = true;
          upload = 900;
          download = 900;
        };
        inherit tunnelPeers;
        tunnelKeyFiles = lib.genAttrs [ "public-edge" "resolver-01" "resolver-02" "fluxer" ] (
          n: "/etc/wireguard/${n}.key"
        );
      };
    };
    environment.etc = lib.mapAttrs' (
      n: _:
      lib.nameValuePair "wireguard/${n}.key" {
        source = "${keys}/router-${n}.key";
        mode = "0400";
      }
    ) (lib.genAttrs [ "public-edge" "resolver-01" "resolver-02" "fluxer" ] (_: null));
    systemd.services.gateway-blocked-update.environment = {
      SPAMHAUS_URL = "http://203.0.113.10:8000";
      COUNTRY_URL = "http://203.0.113.10:8000";
      REFRESH = "0";
      RETRY = "0";
    };
    # The router's rules let it ask for the lists at port 443 only, and the test's server has no certificate.
    mySystem.firewall.connect = [
      {
        protocols = [ "tcp" ];
        port = 8000;
        addresses = [ "203.0.113.10" ];
        interface = "wan0";
      }
    ];
    # The switch and the provider's router still answer; only the tunnels are cut.
    specialisation.deaf.configuration.systemd.services.deaf = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${pkgs.nftables}/bin/nft add table inet deaf '{ chain output { type filter hook output priority 0; oifname wan0 meta l4proto udp drop; }; }'";
        ExecStop = "${pkgs.nftables}/bin/nft delete table inet deaf";
      };
    };
    specialisation.broken.configuration.systemd.network.networks."40-vlan4090".address = lib.mkForce [
      "10.255.0.5/30"
    ];
    # A changed configuration of FRR, which has to take effect without a restart.
    specialisation.changed.configuration.services.frr.config = lib.mkAfter ''
      ip prefix-list changed seq 5 permit 198.51.100.0/24
    '';
  };

  # Node names count in alphabetical order for the MAC addresses: gateway 1, house 2, provider 3.
  nodes.house = {
    imports = [
      common
      plain
    ];
    virtualisation.vlans = [
      trunk
      rescue
    ];
    networking.interfaces = lib.genAttrs [ "eth1" "eth2" ] (_: {
      ipv4.addresses = lib.mkForce [ ];
      ipv6.addresses = lib.mkForce [ ];
    });
    environment.etc."keys".source = keys;
    environment.etc."dns-node/named.conf".source = dnsNode;
    environment.etc."dns-node/zones".source = oldZones;
    environment.systemPackages = [ pkgs.bind ];
    systemd.network = {
      config.networkConfig.ManageForeignRoutes = false;
      netdevs."10-transit" = {
        netdevConfig = {
          Name = "transit";
          Kind = "vlan";
        };
        vlanConfig.Id = 4090;
      };
      networks = {
        "10-trunk" = {
          matchConfig.Name = "eth1";
          vlan = [ "transit" ];
          networkConfig.LinkLocalAddressing = "no";
        };
        # As the switch does: only a prefix, and a default route of its own.
        "20-transit" = {
          matchConfig.Name = "transit";
          address = [
            "10.255.0.2/30"
            "fdc0:ffee:215:fe::2/64"
          ];
          routes = [
            { Gateway = "10.255.0.1"; }
            { Gateway = "fdc0:ffee:215:fe::1"; }
          ];
          networkConfig = {
            DHCP = "ipv6";
            IPv6AcceptRA = false;
          };
          dhcpV6Config = {
            DUIDType = "link-layer";
            DUIDRawData = lib.removePrefix "00:03:" switchDuid;
            IAID = 4090;
            UseAddress = false;
            WithoutRA = "solicit";
            PrefixDelegationHint = "::/59";
          };
        };
        # The two networks behind it. The devices there are namespaces on these bridges.
        "20-vlan10" = {
          matchConfig.Name = "vlan10";
          address = [ "10.1.10.1/24" ];
          networkConfig = {
            ConfigureWithoutCarrier = true;
            DHCPPrefixDelegation = true;
          };
          dhcpPrefixDelegationConfig = {
            UplinkInterface = "transit";
            SubnetId = "0xa";
            Token = "::1";
          };
        };
        "20-vlan20" = {
          matchConfig.Name = "vlan20";
          address = [ "10.1.20.1/24" ];
          networkConfig.ConfigureWithoutCarrier = true;
        };
      };
      netdevs."10-vlan10".netdevConfig = {
        Name = "vlan10";
        Kind = "bridge";
      };
      netdevs."10-vlan20".netdevConfig = {
        Name = "vlan20";
        Kind = "bridge";
      };
    };
    services.frr = {
      bgpd.enable = true;
      config = ''
        router bgp 64516
         bgp router-id 10.255.255.10
         no bgp ebgp-requires-policy
         neighbor 10.255.0.1 remote-as 64513
         neighbor 10.1.20.10 remote-as 64514
         neighbor 10.1.20.12 remote-as 64515
         address-family ipv4 unicast
          network 10.1.10.0/24
          network 10.1.20.0/24
          network 172.31.0.0/24
         exit-address-family
        exit
        ip route 172.31.0.0/24 blackhole
      '';
    };
  };

  nodes.provider = {
    imports = [
      common
      plain
    ];
    virtualisation.vlans = [ wan ];
    networking.interfaces.eth1 = {
      ipv4.addresses = lib.mkForce [ ];
      ipv6.addresses = lib.mkForce [ ];
    };
    environment.etc."keys".source = keys;
    systemd.network = {
      config.networkConfig.ManageForeignRoutes = false;
      networks."10-house" = {
        matchConfig.Name = "eth1";
        address = [ "198.18.0.1/24" ];
        networkConfig = {
          IPv6SendRA = true;
          IPv6AcceptRA = false;
        };
        ipv6SendRAConfig.Managed = true;
      };
    };
    services.dnsmasq = {
      enable = true;
      resolveLocalQueries = false;
      settings = {
        port = 0;
        interface = "eth1";
        dhcp-range = "198.18.0.100,198.18.0.120,255.255.255.0,120s";
        dhcp-option = [ "option:dns-server,198.18.0.1" ];
        log-dhcp = true;
      };
    };
    services.kea.dhcp6 = {
      enable = true;
      settings = {
        interfaces-config = {
          interfaces = [ "eth1" ];
          service-sockets-max-retries = 100;
          service-sockets-retry-wait-time = 500;
        };
        lease-database = {
          type = "memfile";
          persist = false;
        };
        valid-lifetime = 600;
        preferred-lifetime = 600;
        renew-timer = 20;
        # Below what is left of a lease that Kea hands out again (450 s and more): else it leaves the timers out, and networkd asks
        # again only after half the lease.
        rebind-timer = 300;
        subnet6 = [
          {
            id = 1;
            subnet = "2001:db8:1::/64";
            interface = "eth1";
            pools = [ { pool = "2001:db8:1::100 - 2001:db8:1::1ff"; } ];
            pd-pools = [
              {
                prefix = "2001:db8:a000::";
                prefix-len = 48;
                delegated-len = 56;
              }
            ];
          }
        ];
      };
    };
  };

  testScript = lib.readFile ./gateway.py;
}
