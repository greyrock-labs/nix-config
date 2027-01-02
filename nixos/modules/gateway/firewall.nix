# The router's packet filter: what is not named in policy.nix is dropped, in, out and through. Modelled on zariel's firewall.nix.
#
# One table, `inet gateway`, holds either the real rules or the guard, a small set that keeps the router closed and lets it be
# repaired. Every step that replaces the one by the other is one transaction, so there is no moment without either.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.gateway;
  addresses = import ../../addresses.nix;
  networks = import ./networks.nix;
  policy = import ./policy.nix { inherit lib addresses networks; };
  inherit (policy) zones;
  inherit (networks) wan;

  set = items: "{ ${lib.concatStringsSep ", " items} }";
  names = interfaces: set (map (n: ''"${n}"'') interfaces);
  accept = rule: if lib.hasInfix "counter" rule then rule else "${rule} counter accept";

  flows =
    lib.concatMap
      (
        family:
        lib.concatLists (
          lib.mapAttrsToList (
            from:
            lib.mapAttrsToList (
              to: rules: {
                inherit
                  family
                  from
                  to
                  rules
                  ;
              }
            )
          ) policy.${family}
        )
      )
      [
        "ipv4"
        "ipv6"
      ];
  chainOf = f: "${f.family}_${f.from}_${f.to}";
  hookOf =
    f:
    if f.to == "local" then
      "input"
    else if f.from == "local" then
      "output"
    else
      "forward";
  chains = lib.concatMapStrings (f: ''
    chain ${chainOf f} {
      ${lib.concatMapStringsSep "\n  " accept f.rules}
      counter drop
    }
  '') flows;
  dispatch =
    hook:
    lib.concatMapStringsSep "\n" (
      f:
      lib.concatStringsSep " " (
        [ "meta nfproto ${f.family}" ]
        ++ lib.optional (f.from != "local") "iifname ${names zones.${f.from}}"
        ++ lib.optional (f.to != "local") "oifname ${names zones.${f.to}}"
        ++ [ "jump ${chainOf f}" ]
      )
    ) (lib.filter (f: hookOf f == hook) flows);

  # `mySystem.firewall`: what the modules of the services on this machine ask for. Never from or to the provider's side.
  services =
    direction:
    lib.concatMapStringsSep "\n" (
      r:
      let
        side = if direction == "allow" then "iifname" else "oifname";
        address = if direction == "allow" then "saddr" else "daddr";
      in
      lib.concatStringsSep " " (
        [ "meta nfproto ipv4" ]
        ++ [ (if r.interface == null then ''${side} != "${wan}"'' else ''${side} "${r.interface}"'') ]
        ++ lib.optional (r.addresses != [ ]) "ip ${address} ${set r.addresses}"
        ++ [ "meta l4proto ${set r.protocols} th dport ${toString r.port} counter accept" ]
      )
    ) config.mySystem.firewall.${direction};

  # The networks whose devices ask for an address here; those behind office-crs309 have its relay.
  dhcpClients = zones.trusted ++ zones.cameras ++ zones.guest ++ zones.work ++ zones.setup;

  # What the provider's side needs before anything else: an address, a prefix and its router.
  providerIn = ''
    iifname "${wan}" meta nfproto ipv4 udp sport 67 udp dport 68 accept
    iifname "${wan}" ip6 saddr fe80::/10 udp sport 547 udp dport 546 accept
    iifname "${wan}" ip6 hoplimit 255 icmpv6 type { nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert } accept
  '';
  providerOut = ''
    oifname "${wan}" meta nfproto ipv4 udp sport 68 udp dport 67 accept
    oifname "${wan}" meta nfproto ipv6 udp sport 546 udp dport 547 accept
    oifname "${wan}" icmpv6 type { nd-router-solicit, nd-neighbor-solicit, nd-neighbor-advert, mld2-listener-report } accept
  '';
  sshIn = ''
    iifname "vrf-rescue" meta nfproto ipv4 tcp dport 22 accept
  '';

  guard = pkgs.writeTextFile {
    name = "gateway-guard.nft";
    text = ''
      #! ${pkgs.nftables}/bin/nft -f
      table inet gateway {
        comment "guard: the real rules are not loaded"
        chain input {
          type filter hook input priority filter; policy drop;
          iifname "lo" accept
          ${providerIn}
          iifname "${wan}" drop
          ct state invalid drop
          ct state established,related accept
          meta l4proto { icmp, ipv6-icmp } accept
          ${sshIn}
          iifname { "vlan99", "${networks.transit.interface}" } meta nfproto ipv4 tcp dport 22 accept
          iifname "${networks.transit.interface}" ip saddr ${set (lib.attrNames cfg.bgpPeers)} tcp dport 179 accept
          iifname ${names dhcpClients} meta nfproto ipv4 udp dport 67 accept
        }
        chain forward {
          type filter hook forward priority filter; policy drop;
        }
        chain output {
          type filter hook output priority filter; policy accept;
          ${providerOut}
          oifname "${wan}" drop
        }
      }
    '';
    checkPhase = lib.optionalString config.networking.nftables.checkRuleset ''
      cp $out ruleset.conf
      export NIX_REDIRECTS=${
        lib.escapeShellArg (
          lib.concatStringsSep ":" (
            lib.mapAttrsToList (n: v: "${n}=${v}") config.networking.nftables.checkRulesetRedirects
          )
        )
      }
      LD_PRELOAD="${pkgs.buildPackages.libredirect}/lib/libredirect.so ${pkgs.buildPackages.lklWithFirewall.lib}/lib/liblkl-hijack.so" \
        ${pkgs.buildPackages.nftables}/bin/nft --check --file ruleset.conf
    '';
  };
  nft = "${pkgs.nftables}/bin/nft";
  installGuard = pkgs.writeShellScript "gateway-install-guard" ''
    ${nft} list table inet gateway >/dev/null 2>&1 || ${nft} -f ${guard}
  '';
  replaceWithGuard = pkgs.writeTextFile {
    name = "gateway-replace-with-guard.nft";
    executable = true;
    text = ''
      #! ${nft} -f
      table inet gateway
      delete table inet gateway
      include "${guard}"
    '';
  };

  # The nftables module keeps its rules in a let, so the file is taken by its place.
  rulesFile = lib.elemAt config.systemd.services.nftables.serviceConfig.ExecStart 1;
  checkRules = pkgs.writeShellApplication {
    name = "gateway-check-rules";
    runtimeInputs = [ pkgs.nftables ];
    text = ''
      # An installer's kernel may have no nftables. A router that runs always has.
      if [ ! -e /run/booted-system ] && ! nft list tables >/dev/null 2>&1; then
        echo "no nftables in this kernel; the router's rules are not checked" >&2
        exit 0
      fi
      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT
      for file in "$@"; do
        # The list of what the previous rules leave behind is not there yet.
        sed 's|include "/run/nftables/deletions.nft"||' "$file" >"$tmp/rules.nft"
        if ! nft --check --file "$tmp/rules.nft"; then
          echo "these rules do not load: $file" >&2
          exit 1
        fi
      done
    '';
  };

  sandbox = import ./sandbox.nix // {
    CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
    RestrictAddressFamilies = [
      "AF_UNIX"
      "AF_NETLINK"
    ];
    MemoryMax = "256M";
    TasksMax = 64;
  };
in
{
  options.mySystem.gateway = {
    dnsServers = lib.mkOption {
      type = lib.types.nonEmptyListOf lib.types.str;
      default = [
        addresses.dns-01.address
        addresses.dns-02.address
      ];
      description = "The DNS servers every network may ask. Port 53 to any other is redirected to the first.";
    };
    notRedirected = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      # Home Assistant asks outside servers itself when it renews its certificate.
      default = [ "10.1.10.3" ];
      description = "Devices that may ask another DNS server.";
    };
  };

  config = lib.mkIf config.mySystem.traits.gateway {
    assertions = [
      {
        assertion = lib.hasInfix "nftables-rules" (toString rulesFile);
        message = "The nftables module starts its programs in another order now; nixos/modules/gateway/firewall.nix takes the rules by place.";
      }
      {
        assertion = lib.all (
          f:
          f.rules != [ ]
          && lib.all (z: z == "local" || zones ? ${z}) [
            f.from
            f.to
          ]
        ) flows;
        message = "nixos/modules/gateway/policy.nix names a zone that does not exist, or a pair without rules.";
      }
    ];

    networking.firewall.enable = false;
    environment.systemPackages = [ checkRules ];

    # In the switch script, before anything changes. The build checks the rules too, but in another kernel.
    system.preSwitchChecks.gateway-rules = ''
      ${lib.getExe checkRules} ${rulesFile} ${guard}
    '';

    # Once at boot, before any link is up, and only if there is no table yet. Stopping it leaves the table alone.
    systemd.services.gateway-guard = {
      description = "Close the router until its firewall is loaded";
      wantedBy = [ "sysinit.target" ];
      before = [
        "nftables.service"
        "network-pre.target"
      ];
      wants = [ "network-pre.target" ];
      after = [ "systemd-modules-load.service" ];
      unitConfig.DefaultDependencies = false;
      startLimitIntervalSec = 0;
      restartIfChanged = false;
      serviceConfig = sandbox // {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = installGuard;
        Restart = "on-failure";
        RestartSec = "2s";
      };
    };

    systemd.services.nftables = {
      startLimitIntervalSec = 0;
      serviceConfig = sandbox // {
        # First, so that a failure after it finds the guard in place.
        ExecStartPre = [ installGuard ];
        ExecStop = lib.mkForce [ replaceWithGuard ];
        Restart = "on-failure";
        RestartSec = "5s";
        RestartSteps = 4;
        RestartMaxDelaySec = "60s";
      };
    };

    networking.nftables = {
      enable = true;
      flushRuleset = false;
      tables.gateway = {
        family = "inet";
        content = ''
          set dns_servers {
            type ipv4_addr
            elements = ${set cfg.dnsServers}
          }
          set time_servers {
            type ipv4_addr
            elements = ${set addresses.ntp}
          }
          # No such source comes from the internet.
          set not_internet {
            type ipv4_addr; flags interval
            elements = { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/3 }
          }

          # The guard has no such counter, so this tells the two apart.
          counter policy_loaded { }

          ${chains}

          # Each interface accepts only the addresses that belong behind it.
          chain sources {
            iifname "${wan}" ip saddr @not_internet counter drop
            iifname "${wan}" ip6 saddr != :: fib saddr . iif oif missing counter drop
            ${lib.concatStringsSep "\n  " (
              lib.mapAttrsToList (n: s: ''iifname "${n}" ip saddr != ${set s} counter drop'') policy.sources
            )}
            iifname ${
              names (zones.transit ++ zones.guest)
            } ip6 saddr != :: fib saddr . iif oif missing counter drop
          }

          chain input {
            type filter hook input priority filter; policy drop;
            iifname "lo" accept
            ${providerIn}
            # A device without an address yet.
            iifname ${names dhcpClients} ip saddr 0.0.0.0 udp sport 68 udp dport 67 accept
            ct state invalid counter drop
            ct state established,related accept
            ${sshIn}
            jump sources
            icmp type echo-request limit rate 100/second burst 200 packets accept
            icmpv6 type echo-request limit rate 100/second burst 200 packets accept
            iifname ${
              names (zones.transit ++ zones.guest)
            } ip6 hoplimit 255 icmpv6 type { nd-router-solicit, nd-neighbor-solicit, nd-neighbor-advert } accept
            # office-crs309 asks for its prefix (ipv6.nix).
            iifname ${names zones.transit} ip6 saddr fe80::/10 udp dport 547 accept
            iifname ${names dhcpClients} meta nfproto ipv4 udp dport 67 accept
            ${services "allow"}
            ${dispatch "input"}
          }
          chain forward {
            type filter hook forward priority filter; policy drop;
            ct state invalid counter drop
            ct state established,related accept
            jump sources
            # An address of ours that does not exist never leaves for the internet.
            oifname "${wan}" ip daddr 10.0.0.0/8 counter reject
            oifname "${wan}" ip6 daddr fc00::/7 counter reject
            ${dispatch "forward"}
          }

          chain output {
            type filter hook output priority filter; policy drop;
            oifname "lo" accept
            # Answers on rescue0 pass here a second time, untracked, by the VRF; the first pass is filtered below.
            oifname "vrf-rescue" accept
            ${providerOut}
            ct state invalid counter drop
            ct state established,related accept
            oifname != "${wan}" meta nfproto ipv4 udp sport 67 udp dport 68 accept
            oifname ${names (zones.transit ++ zones.guest)} meta l4proto ipv6-icmp accept
            oifname ${names zones.transit} ip6 daddr fe80::/10 udp sport 547 accept
            # Kea asks whether an address is free; the checks ask the provider and office-crs309.
            icmp type echo-request accept
            icmpv6 type echo-request accept
            ${services "connect"}
            ${dispatch "output"}
          }

          chain mss {
            type filter hook forward priority mangle; policy accept;
            tcp flags & (syn | rst) == syn tcp option maxseg size set rt mtu
          }

          # A device with a DNS server of its own set is sent to ours. Not asked: VLAN 20, VLAN 30 and Work.
          chain dns_to_ours {
            type nat hook prerouting priority dstnat; policy accept;
            ip daddr @dns_servers accept
            ${lib.optionalString (cfg.notRedirected != [ ]) "ip saddr ${set cfg.notRedirected} accept"}
            iifname ${
              names [
                "vlan50"
                "vlan60"
                "vlan99"
                "vlan4000"
              ]
            } meta nfproto ipv4 meta l4proto { tcp, udp } th dport 53 counter dnat ip to ${lib.head cfg.dnsServers}
            iifname ${names zones.transit} ip saddr ${addresses.internalNetwork} meta l4proto { tcp, udp } th dport 53 counter dnat ip to ${lib.head cfg.dnsServers}
          }
          chain source_nat {
            type nat hook postrouting priority srcnat; policy accept;
            oifname "${wan}" meta nfproto ipv4 counter masquerade
            # Or VLAN 10 would get the answer past the router, from an address it did not ask.
            iifname ${names zones.transit} oifname ${names zones.transit} ct status dnat counter masquerade
          }
        '';
      };
    };
  };
}
