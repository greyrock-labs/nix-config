{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem;
in
{
  # The baseline of a headless server (trait `server`): systemd-networkd instead of NetworkManager, passwordless sudo
  # for the primary user (who has no password and logs in with a key only), sshd hardened as home-ops' playbooks did it,
  # and a short list of tools. Desktop parts (Plasma, home-manager, the desktop services and packages) stay off.
  options.mySystem.network.dhcpInterface = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "eno1";
    description = ''
      The wired interface that takes its IPv4 address, DNS servers and NTP servers from DHCP (Kea, which holds a
      reservation for each home server in NetBox) and its IPv6 addresses from router advertisements. systemd-networkd
      hands the lease's NTP servers to systemd-timesyncd. Null leaves the network to the host.
    '';
  };

  options.mySystem.network.static = lib.mkOption {
    type = lib.types.nullOr (
      lib.types.submodule {
        options = {
          macAddress = lib.mkOption {
            type = lib.types.str;
            example = "00:16:3c:97:22:4d";
            description = "MAC address of the interface, which names it whatever the kernel calls it.";
          };
          address = lib.mkOption {
            type = lib.types.str;
            example = "64.188.8.13/24";
            description = "The IPv4 address with its prefix length.";
          };
          gateway = lib.mkOption {
            type = lib.types.str;
            example = "64.188.8.1";
            description = "The IPv4 default gateway.";
          };
          dns = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            # Quad9, as the Fedora VPSs had it (home-ops ansible/<host>/templates/<host>.nmconnection): not home DNS, so a
            # VPS still resolves, alerts and reaches the CrowdSec LAPI when every home resolver is down.
            default = [
              "9.9.9.9"
              "149.112.112.112"
            ];
            description = "DNS servers.";
          };
          extraAddresses = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [ "10.1.20.30/24" ];
            description = ''
              More IPv4 addresses on the same interface (dns-01 and dns-02: Kea's address). They get no prefix route
              and the default route prefers the first address, so every connection the host opens leaves from
              `address` (OpenBao binds each host's AppRole to it).
            '';
          };
          probeExtraAddresses = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Whether systemd-networkd asks the network first whether another machine has one of `extraAddresses`, and
              leaves that address alone then (RFC 5227).
            '';
          };
          ntp = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [ "10.1.20.16" ];
            description = "NTP servers for systemd-timesyncd; empty keeps its defaults.";
          };
          mtu = lib.mkOption {
            type = lib.types.nullOr lib.types.ints.positive;
            default = null;
            example = 9000;
            description = "MTU of the interface (9000 for jumbo frames); null keeps the kernel's default, 1500.";
          };
        };
      }
    );
    default = null;
    description = ''
      A static IPv4 address on the machine's one wired interface, for a host without DHCP (the RackNerd VPSs) or one
      that serves DHCP itself (dns-01, dns-02). IPv6
      addresses come from router advertisements, as NetworkManager's `method=auto` took them on Fedora. Null leaves the
      network to the host.
    '';
  };

  config = lib.mkIf cfg.traits.server (
    lib.mkMerge [
      {
        networking.useNetworkd = true;
        networking.useDHCP = false;
        services.resolved.enable = true;

        # The primary user has no password (key-only SSH, nixos/modules/ssh.nix), as `todd` on the Fedora hosts had
        # passwordless sudo (home-ops ansible/<host>/playbook.yaml).
        security.sudo.wheelNeedsPassword = false;

        # comin adds a generation for every deployment (nixos/modules/comin.nix); keep the ESP from filling.
        boot.loader.systemd-boot.configurationLimit = lib.mkDefault 10;

        services.fstrim.enable = true;

        environment.systemPackages = with pkgs; [
          bind # dig
          btop
          curl
          dmidecode
          ethtool
          jq
          lsof
          nvme-cli
          openssl
          pciutils
          rsync
          smartmontools
          tcpdump
          tmux
          usbutils
          vim
        ];
      }

      (lib.mkIf (cfg.network.dhcpInterface != null) {
        systemd.network.networks."10-lan" = {
          matchConfig.Name = cfg.network.dhcpInterface;
          networkConfig = {
            DHCP = "ipv4";
            IPv6AcceptRA = true;
          };
          linkConfig.RequiredForOnline = "routable";
        };
      })

      (lib.mkIf (cfg.network.static != null) {
        systemd.network.networks."10-wan" =
          let
            s = cfg.network.static;
          in
          {
            matchConfig.MACAddress = s.macAddress;
            address = [ s.address ];
            inherit (s) dns;
            networkConfig.IPv6AcceptRA = true;
            linkConfig = {
              RequiredForOnline = "routable";
            }
            // lib.optionalAttrs (s.mtu != null) { MTUBytes = toString s.mtu; };
          }
          // (
            if s.extraAddresses == [ ] then
              { gateway = [ s.gateway ]; }
            else
              {
                addresses = map (
                  a:
                  {
                    Address = a;
                    AddPrefixRoute = false;
                  }
                  // lib.optionalAttrs s.probeExtraAddresses { DuplicateAddressDetection = "ipv4"; }
                ) s.extraAddresses;
                routes = [
                  {
                    Gateway = s.gateway;
                    PreferredSource = lib.head (lib.splitString "/" s.address);
                  }
                ];
              }
          )
          // lib.optionalAttrs (s.ntp != [ ]) { inherit (s) ntp; };
      })

      # sshd as home-ops hardened it on the Fedora hosts (ansible/<host>/playbook.yaml, "Harden sshd_config"): hybrid
      # post-quantum key exchange only, three tries, 20 seconds to log in. The rest is nixos/modules/ssh.nix.
      (lib.mkIf cfg.traits.sshServer {
        services.openssh.settings = {
          KexAlgorithms = [
            "mlkem768x25519-sha256"
            "sntrup761x25519-sha512"
            "sntrup761x25519-sha512@openssh.com"
          ];
          MaxAuthTries = 3;
          LoginGraceTime = 20;
        };
      })
    ]
  );
}
