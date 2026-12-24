{
  config,
  lib,
  pkgs,
  ...
}:
let
  addresses = import ../addresses.nix;
  cfg = config.mySystem.wgHome;
in
{
  # A VPS's WireGuard tunnel home, `wg-home`, as home-ops' playbooks set it up with wg-quick (for the resolvers
  # ansible/dns-upstream/templates/wg-home.conf.j2, removed in home-ops #1870): the VPS dials office-gw at home-wan.greyrock.io (the router's
  # MikroTik cloud name, which follows its WAN address; office-gw has no endpoint for the peer), MTU 1420, a 25 s
  # keepalive, and a route through the tunnel for every allowed prefix. office-gw drops new connections from the tunnel
  # except to the destinations it names (home-ops docs/network/router-baseline.md).
  #
  # The private key cannot come from OpenBao: OpenBao is reached through this tunnel. It is a file placed at install
  # (nixos-anywhere --extra-files), root-only; systemd-networkd reads it through LoadCredential. The value is the one in
  # OpenBao `kv/ansible/<host>/wireguard-mikrotik` (`private_key`), whose public key office-gw's peer has.
  options.mySystem.traits.wgHome = lib.mkEnableOption "the WireGuard tunnel home (wg-home) of a VPS";

  options.mySystem.wgHome = {
    address = lib.mkOption {
      type = lib.types.str;
      example = "10.254.53.6";
      description = "This side's tunnel address (a /32).";
    };
    routerAddress = lib.mkOption {
      type = lib.types.str;
      example = "10.254.53.5";
      description = "office-gw's address on the tunnel.";
    };
    port = lib.mkOption {
      type = lib.types.port;
      example = 51832;
      description = "office-gw's listening port for this tunnel.";
    };
    routerPublicKey = lib.mkOption {
      type = lib.types.str;
      description = "office-gw's public key for this tunnel (`wg show wg-home` on the Fedora host).";
    };
    allowedIPs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Home prefixes reached through the tunnel, beside office-gw's tunnel address, the NAS OpenBao and envoy-internal,
        which every tunnel has. Each gets a route through the tunnel; packets from other sources are dropped.
      '';
    };
    privateKeyFile = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/wireguard/wg-home.key";
      description = "This side's private key, placed at install, root-only (mode 0400).";
    };
  };

  config = lib.mkIf config.mySystem.traits.wgHome {
    mySystem.wgHome.allowedIPs = [
      "${cfg.routerAddress}/32"
      # The NAS OpenBao (bao.greyrock.io): the OpenBao agent logs in with the host's AppRole, which is bound to the
      # tunnel address (docs/servers/README.md, "Secrets").
      "${addresses.nasServices}/32"
      # envoy-internal, which serves the binary cache niks3.greyrock.io and Forgejo, git.greyrock.io, which comin polls
      # (docs/servers/README.md, "Builds and the binary cache"; office-gw rule `… to niks3 on envoy-internal`).
      "${addresses.envoyInternal}/32"
    ];

    # These names are only in the internal zone, and a VPS resolves through Quad9.
    networking.hosts = {
      ${addresses.nasServices} = [ "bao.greyrock.io" ];
      ${addresses.envoyInternal} = [
        "git.greyrock.io"
        "niks3.greyrock.io"
      ];
    };

    # Take from niks3 only what cache.nixos.org (priority 40) does not have: niks3 announces 30 and would be asked first, but
    # through the tunnel it is about 70 times slower (docs/cache.md).
    nix.settings.extra-substituters = lib.mkForce [ "https://niks3.greyrock.io?priority=50" ];

    # systemd-networkd sets the interface up (networking.wireguard.useNetworkd follows networking.useNetworkd, which
    # nixos/modules/server.nix sets).
    networking.wireguard.interfaces.wg-home = {
      ips = [ "${cfg.address}/32" ];
      mtu = 1420;
      inherit (cfg) privateKeyFile;
      peers = [
        {
          name = "office-gw";
          publicKey = cfg.routerPublicKey;
          endpoint = "home-wan.greyrock.io:${toString cfg.port}";
          persistentKeepalive = 25;
          allowedIPs = lib.unique cfg.allowedIPs;
        }
      ];
    };

    # The host is online once its public interface is; a tunnel that cannot reach home must not hold the boot.
    systemd.network.networks."40-wg-home".linkConfig.RequiredForOnline = "no";

    # systemd-networkd resolves the endpoint once, when it sets the interface up, for any address family, and takes the
    # first answer. home-wan.greyrock.io has an AAAA record as well, and the VPSs have no global IPv6 address: on
    # resolver-01's first boot (2026-12-22) networkd took the IPv6 address and the tunnel never shook hands. networkd
    # also never resolves the name again, so the tunnel would not follow a new WAN address. This sets the peer's
    # endpoint to the name's IPv4 address once the network is up and every 5 minutes after.
    systemd.services.wg-home-endpoint = {
      description = "Set wg-home's endpoint to home-wan.greyrock.io's IPv4 address";
      after = [
        "network-online.target"
        "systemd-networkd.service"
      ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      path = [
        pkgs.getent
        pkgs.wireguard-tools
      ];
      serviceConfig = {
        Type = "oneshot";
        # The netdev may not exist yet right after networkd starts.
        Restart = "on-failure";
        RestartSec = "10s";
      };
      script = ''
        if ! answer=$(getent ahostsv4 home-wan.greyrock.io); then
          echo "home-wan.greyrock.io does not resolve to an IPv4 address" >&2
          exit 1
        fi
        address=$(printf '%s\n' "$answer" | head -n 1 | cut -d ' ' -f 1)
        case "$address" in
          "" | *[!0-9.]*)
            echo "unexpected answer for home-wan.greyrock.io: '$address'" >&2
            exit 1
            ;;
        esac
        wg set wg-home peer ${lib.escapeShellArg cfg.routerPublicKey} endpoint "$address:${toString cfg.port}"
        echo "endpoint $address:${toString cfg.port}"
      '';
    };
    systemd.timers.wg-home-endpoint = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnActiveSec = "5min";
        OnUnitActiveSec = "5min";
      };
    };

    systemd.tmpfiles.rules = [ "d /var/lib/wireguard 0700 root root -" ];
  };
}
