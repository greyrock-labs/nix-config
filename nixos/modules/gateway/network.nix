# The router's links: the trunk with its VLANs, the provider's port, the four tunnels and the port for repairs, all by
# systemd-networkd. Modelled on zariel's network.nix (docs/servers/gateway.md).
{
  config,
  lib,
  ...
}:
let
  cfg = config.mySystem.gateway;
  networks = import ./networks.nix;
  inherit (networks) transit tunnels;
  # No link-local address and no forwarding where the RB5009 has no IPv6 either.
  ipv4Only = {
    LinkLocalAddressing = "no";
    IPv6Forwarding = false;
  };
  # Everything is set up without a link too: all of it loses the trunk when office-crs309 restarts, and services bind to
  # these addresses.
  always = {
    ConfigureWithoutCarrier = true;
    IPv6AcceptRA = false;
  };
  optional.RequiredForOnline = "no";
in
{
  options.mySystem.gateway =
    let
      mac =
        what:
        lib.mkOption {
          type = lib.types.strMatching "([0-9a-f]{2}:){5}[0-9a-f]{2}";
          description = "MAC address ${what}.";
        };
    in
    {
      ports = {
        trunk = mac "of the SFP+ port with the trunk to office-crs309, by which the port is found";
        wan = mac "of the SFP+ port with the small switch and the modem, by which the port is found";
        rescue = mac "of the port for repairs, by which the port is found";
      };
      provider = {
        macAddress = mac "the provider sees, which is the RB5009's";
        iaid = lib.mkOption {
          type = lib.types.ints.u32;
          description = "The DHCPv6 IAID the RB5009 uses. The DUID is type 3, from `macAddress`.";
        };
      };
      tunnelPeers = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = import ./tunnel-keys.nix;
        defaultText = lib.literalMD "the keys in `tunnel-keys.nix`";
        description = "The public key of each VPS.";
      };
      tunnelKeyFiles = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        description = "The file with the private key of each tunnel.";
      };
    };

  config = lib.mkIf config.mySystem.traits.gateway {
    assertions = [
      {
        assertion = lib.attrNames cfg.tunnelKeyFiles == lib.attrNames tunnels;
        message = "mySystem.gateway.tunnelKeyFiles needs exactly ${toString (lib.attrNames tunnels)}.";
      }
    ];

    networking.nameservers = [ "1.1.1.1" ];

    boot.kernel.sysctl = {
      # Forwarding is always on: the firewall alone decides what is routed.
      "net.ipv4.conf.all.forwarding" = 1;
      "net.ipv6.conf.all.forwarding" = 1;
      "net.ipv4.conf.all.accept_redirects" = 0;
      "net.ipv4.conf.default.accept_redirects" = 0;
      "net.ipv6.conf.all.accept_redirects" = 0;
      "net.ipv6.conf.default.accept_redirects" = 0;
      "net.ipv4.conf.all.send_redirects" = 0;
      "net.ipv4.conf.default.send_redirects" = 0;
      # The firewall checks where a source address belongs.
      "net.ipv4.conf.all.rp_filter" = 0;
      "net.ipv4.conf.default.rp_filter" = 0;
      # sshd also answers on rescue0, which has routes of its own.
      "net.ipv4.tcp_l3mdev_accept" = 1;
    };

    systemd.network = {
      wait-online.enable = false;
      # FRR's routes stay when networkd restarts.
      config.networkConfig = {
        ManageForeignRoutes = false;
        ManageForeignRoutingPolicyRules = false;
        ManageForeignNextHops = false;
      };
      config.dhcpV6Config = {
        DUIDType = "link-layer";
        DUIDRawData = "00:01:${cfg.provider.macAddress}";
      };

      links = {
        "10-trunk0" = {
          matchConfig.PermanentMACAddress = cfg.ports.trunk;
          linkConfig.Name = networks.trunk;
        };
        "10-wan0" = {
          matchConfig.PermanentMACAddress = cfg.ports.wan;
          linkConfig = {
            Name = networks.wan;
            MACAddressPolicy = "none";
            MACAddress = cfg.provider.macAddress;
          };
        };
        "10-rescue0" = {
          matchConfig.PermanentMACAddress = cfg.ports.rescue;
          linkConfig.Name = networks.rescue.interface;
        };
      };

      netdevs =
        lib.mapAttrs' (
          name: v:
          lib.nameValuePair "30-${name}" {
            netdevConfig = {
              Name = name;
              Kind = "vlan";
              MTUBytes = toString v.mtu;
            };
            vlanConfig.Id = v.id;
          }
        ) networks.vlans
        // lib.mapAttrs' (
          name: t:
          lib.nameValuePair "30-wg-${name}" {
            netdevConfig = {
              Name = "wg-${name}";
              Kind = "wireguard";
              MTUBytes = "1420";
            };
            wireguardConfig = {
              ListenPort = t.port;
              PrivateKeyFile = cfg.tunnelKeyFiles.${name};
            };
            wireguardPeers = [
              {
                PublicKey = cfg.tunnelPeers.${name};
                AllowedIPs = [ "${t.peer}/32" ];
              }
            ];
          }
        ) tunnels
        // {
          # Keeps the routes of rescue0 out of everybody else's.
          "20-vrf-rescue" = {
            netdevConfig = {
              Name = "vrf-rescue";
              Kind = "vrf";
            };
            vrfConfig.Table = 1254;
          };
        };

      networks =
        lib.mapAttrs' (
          name: v:
          lib.nameValuePair "40-${name}" (
            {
              matchConfig.Name = name;
              address = [ v.address ];
              networkConfig = always // lib.optionalAttrs (!v ? ula && name != transit.interface) ipv4Only;
              linkConfig = optional;
            }
            // lib.optionalAttrs (v ? ula) {
              addresses = [
                {
                  Address = "${v.ula}1/64";
                  DuplicateAddressDetection = "none";
                }
              ];
              networkConfig = always // {
                IPv6SendRA = true;
                DHCPPrefixDelegation = true;
              };
              # No DNS server in it: devices would go around the blocking.
              ipv6SendRAConfig.EmitDNS = false;
              ipv6Prefixes = [ { Prefix = "${v.ula}/64"; } ];
              dhcpPrefixDelegationConfig = {
                UplinkInterface = networks.wan;
                SubnetId = v.subnet;
                Token = "::1";
                Announce = true;
              };
            }
            // lib.optionalAttrs (name == transit.interface) {
              addresses = [
                {
                  Address = transit.ula;
                  DuplicateAddressDetection = "none";
                }
              ];
              # Until the BGP session with the switch stands, and the cluster's and the NAS's sessions need VLAN 20 before it.
              routes =
                map (n: {
                  Destination = n;
                  Gateway = transit.switch;
                }) transit.networks
                ++ map (n: {
                  Destination = n;
                  Gateway = transit.switchUla;
                }) transit.ulas;
            }
          )
        ) networks.vlans
        // lib.mapAttrs' (
          name: t:
          lib.nameValuePair "40-wg-${name}" {
            matchConfig.Name = "wg-${name}";
            address = [ t.address ];
            networkConfig = always // ipv4Only;
            linkConfig = optional;
          }
        ) tunnels
        // {
          "30-trunk0" = {
            matchConfig.Name = networks.trunk;
            address = [ networks.untagged.address ];
            vlan = lib.attrNames networks.vlans;
            networkConfig = always // ipv4Only;
            linkConfig = optional // {
              MTUBytes = "9000";
            };
          };

          "30-wan0" = {
            matchConfig.Name = networks.wan;
            networkConfig = {
              DHCP = "yes";
              # Also with forwarding on. Only the default route is taken from it.
              IPv6AcceptRA = true;
              # A restart of networkd, or three seconds without a link, must not give the address back.
              KeepConfiguration = "dynamic-on-stop";
              IgnoreCarrierLoss = "3s";
            };
            # gateway-wan.service raises it, behind a firewall.
            linkConfig = optional // {
              ActivationPolicy = "manual";
            };
            dhcpV4Config = {
              # Type 1 and the MAC address, as the RB5009 sends it.
              ClientIdentifier = "mac";
              # The RB5009 sends its name too, but nothing at the provider depends on it.
              SendHostname = false;
              UseHostname = false;
              UseDNS = false;
              UseNTP = false;
              UseDomains = false;
            };
            dhcpV6Config = {
              IAID = cfg.provider.iaid;
              PrefixDelegationHint = "::/56";
              WithoutRA = "solicit";
              UseDNS = false;
              UseNTP = false;
              UseHostname = false;
            };
            ipv6AcceptRAConfig = {
              UseDNS = false;
              UseDomains = false;
              UseAutonomousPrefix = false;
            };
          };

          "30-vrf-rescue" = {
            matchConfig.Name = "vrf-rescue";
            networkConfig = always // ipv4Only // { IPv4Forwarding = false; };
            linkConfig = optional;
          };
          "30-rescue0" = {
            matchConfig.Name = networks.rescue.interface;
            address = [ networks.rescue.address ];
            networkConfig =
              always
              // ipv4Only
              // {
                IPv4Forwarding = false;
                VRF = "vrf-rescue";
              };
            linkConfig = optional;
          };
        };
    };

    # The provider's port goes up only behind a firewall: the real rules, or the guard that stands in for them (firewall.nix).
    # Bound to the device, so a port that appears late goes up too. Stopping it takes nothing down.
    systemd.services.gateway-wan = {
      description = "Raise the provider's port behind the firewall";
      bindsTo = [ "sys-subsystem-net-devices-${networks.wan}.device" ];
      after = [
        "sys-subsystem-net-devices-${networks.wan}.device"
        "systemd-networkd.service"
        "gateway-guard.service"
      ];
      wantedBy = [
        "sys-subsystem-net-devices-${networks.wan}.device"
        "systemd-networkd.service"
      ];
      wants = [ "systemd-networkd.service" ];
      requires = [ "gateway-guard.service" ];
      restartIfChanged = false;
      startLimitIntervalSec = 0;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${config.systemd.package}/bin/networkctl up ${networks.wan}";
        Restart = "on-failure";
        RestartSec = 2;
      };
    };

    systemd.services.systemd-networkd = {
      startLimitIntervalSec = 0;
      serviceConfig = {
        Restart = "on-failure";
        RestartSec = "1s";
      };
    };
  };
}
