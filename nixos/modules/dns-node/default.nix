{
  config,
  lib,
  pkgs,
  ...
}:
let
  addresses = import ../../addresses.nix;
  cfg = config.mySystem.dnsNode;
  host = config.networking.hostName;
  otherNodes = lib.remove host [
    "dns-01"
    "dns-02"
    "dns-03"
  ];
in
{
  imports = [
    ./dnsdist.nix
    ./blocky.nix
    ./knot.nix
    ./greyrock-zone.nix
    ./announce.nix
    ./query-log.nix
    ./metrics.nix
  ];

  # A DNS node (docs/servers/dns-redesign.md, "The DNS nodes"). A query goes to dnsdist, which sends it to BIND (the house's
  # names), to Blocky (the filtered networks) or to Knot Resolver (the rest, and what Blocky lets through). All nodes are
  # the same but for their address, so any of them can go. They have to start with nothing else running: nothing here waits
  # for OpenBao, the cluster or the internet once it has run.
  options.mySystem.traits.dnsNode = lib.mkEnableOption "a DNS node: dnsdist, Blocky, Knot Resolver and BIND";

  options.mySystem.dnsNode = {
    address = lib.mkOption {
      type = lib.types.str;
      example = "10.1.20.34";
      description = "The host's own address.";
    };
    announce = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether the node announces the shared address while its parts work, and so gets the clients' queries.";
    };
    clusterServers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = addresses.clusterDns;
      defaultText = lib.literalMD "`clusterDns` in `nixos/addresses.nix`";
      description = "The cluster's name servers, from which greyrock.io is copied.";
    };
    fallback = lib.mkOption {
      type = lib.types.nonEmptyListOf (
        lib.types.submodule {
          options = {
            address = lib.mkOption {
              type = lib.types.str;
              description = "The resolver's address.";
            };
            hostname = lib.mkOption {
              type = lib.types.str;
              description = "The name in its certificate.";
            };
          };
        }
      );
      default = [
        {
          address = "9.9.9.9";
          hostname = "dns.quad9.net";
        }
        {
          address = "1.1.1.1";
          hostname = "cloudflare-dns.com";
        }
      ];
      description = "The public resolvers, asked over TLS, for when the two VPSs do not answer.";
    };
    peers = lib.mkOption {
      type = lib.types.listOf (lib.types.enum otherNodes);
      default = [ ];
      example = [ "dns-02" ];
      description = "The other nodes that are DNS nodes already. All of them must answer before this one reboots itself.";
    };
  };

  config = lib.mkIf config.mySystem.traits.dnsNode {
    mySystem = {
      bind = {
        enable = true;
        inherit (cfg) address;
        recursion = true;
        internal = {
          role = "secondary";
          primaries = [
            "dhcp-01"
            "dhcp-02"
          ];
        };
      };

      openbaoAgent.waitForServer = true;

      network.static.dns = [ "127.0.0.1" ] ++ map (h: addresses.${h}.address) otherNodes;

      autoReboot.checks.dns-node = lib.getExe (
        pkgs.writeShellApplication {
          name = "reboot-check-dns-node";
          runtimeInputs = [
            pkgs.dig
            pkgs.gnugrep
          ];
          # What a node needs to have the shared address (shared-address.sh), and a public name.
          text = lib.concatMapStrings (peer: ''
            for question in "internal.greyrock.io SOA" "bao.greyrock.io A" "blocky-check.internal.greyrock.io A" \
              "knot-check.internal.greyrock.io A" "cloudflare.com A"; do
              # A record, and not one of dig's own remarks, which begin with a semicolon.
              # shellcheck disable=SC2086
              dig +noall +answer +time=3 +tries=2 @${addresses.${peer}.address} $question | grep '^[^;]' >/dev/null ||
                { echo "${peer} does not answer $question"; exit 1; }
            done
          '') cfg.peers;
        }
      );
    };

    # OpenBao's name is in greyrock.io, which this host serves itself.
    networking.hosts.${addresses.nasServices} = [ "bao.greyrock.io" ];

    # dnsdist and Vector bind addresses that the host gets later: the shared one, and its own at boot.
    boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;

    networking.firewall = {
      allowedTCPPorts = [ 53 ];
      allowedUDPPorts = [ 53 ];
      # BIND itself: the other DNS nodes, and the cluster, whose notifications and transfers leave from its nodes' addresses.
      # The DHCP nodes are in ../bind.
      extraCommands =
        lib.concatMapStrings
          (source: ''
            iptables -A nixos-fw -p tcp -s ${source} --dport 5301 -j nixos-fw-accept
            iptables -A nixos-fw -p udp -s ${source} --dport 5301 -j nixos-fw-accept
          '')
          (
            map (h: addresses.${h}.address) otherNodes
            ++ [
              addresses.k8s-01
              addresses.k8s-02
              addresses.k8s-03
            ]
          );
    };
  };
}
