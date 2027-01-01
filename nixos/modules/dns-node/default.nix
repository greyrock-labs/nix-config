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
    "ns-01"
    "ns-02"
    "ns-03"
  ];
in
{
  imports = [
    ./dnsdist.nix
    ./blocky.nix
    ./knot.nix
    ./bind-check.nix
    ./announce.nix
    ./query-log.nix
    ./metrics.nix
    ./probes.nix
  ];

  # A DNS node (docs/servers/dns-redesign.md, "The DNS nodes"). A query goes to dnsdist, which sends it to BIND (the house's
  # names), to the cluster's BIND (the names of its apps), to Blocky (the filtered networks) or to Knot Resolver (the rest,
  # and what Blocky lets through). All nodes are the same but for their address, so any of them can go. They have to start
  # with nothing else running: nothing here waits for the cluster or the internet. The host has the trait `sops`.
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
      type = lib.types.nonEmptyListOf lib.types.str;
      default = addresses.clusterDns;
      defaultText = lib.literalMD "`clusterDns` in `nixos/addresses.nix`";
      description = "The cluster's name server, which is asked for the names below greyrock.io.";
    };
    blockedName = lib.mkOption {
      type = lib.types.str;
      default = "dns-check.doubleclick.net";
      readOnly = true;
      internal = true;
      description = ''
        A name nobody else asks for, below `*.doubleclick.net` in HaGeZi's Pro++ list. Blocky has to block it, and Knot has an
        address of its own for it, so an answer with that address means that Blocky does not filter.
      '';
    };
    publicName = lib.mkOption {
      type = lib.types.str;
      default = "example.com";
      readOnly = true;
      internal = true;
      description = "A public name that Blocky has to let through (probes.nix).";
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
      example = [ "ns-02" ];
      description = "The other nodes that are DNS nodes already. All of them must answer before this one reboots itself.";
    };
  };

  config = lib.mkIf config.mySystem.traits.dnsNode {
    assertions = [
      {
        assertion = config.mySystem.traits.sops;
        message = "mySystem.traits.dnsNode needs mySystem.traits.sops.";
      }
      {
        # The node's own checks ask on loopback, so they would not notice.
        assertion = lib.hasPrefix "ns-" host && cfg.address == (addresses.${host} or { }).address or null;
        message = "mySystem.dnsNode.address must be the address of this host in nixos/addresses.nix, where the other nodes ask it.";
      }
    ];

    mySystem = {
      bind = {
        enable = true;
        inherit (cfg) address;
        recursion = true;
        internal.role = "secondary";
      };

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
            for question in "internal.greyrock.io SOA" "blocky-check.internal.greyrock.io A" \
              "knot-check.internal.greyrock.io A" "cloudflare.com A"; do
              # A record, and not one of dig's own remarks, which begin with a semicolon.
              # shellcheck disable=SC2086
              dig +noall +answer +time=3 +tries=2 @${addresses.${peer}.address} $question | grep '^[^;]' >/dev/null ||
                { echo "${peer} does not answer $question"; exit 1; }
            done
            dig +noall +comments +time=3 +tries=2 @${addresses.${peer}.address} ${cfg.blockedName} A | grep 'status: NXDOMAIN' >/dev/null ||
              { echo "${peer} does not block ${cfg.blockedName}"; exit 1; }
          '') cfg.peers;
        }
      );
    };

    # dnsdist and Vector bind addresses that the host gets later: the shared one, and its own at boot.
    boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;

    networking.firewall = {
      allowedTCPPorts = [ 53 ];
      allowedUDPPorts = [ 53 ];
    };
  };
}
