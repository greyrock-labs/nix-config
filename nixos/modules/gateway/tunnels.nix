# The tunnels to the VPSs. Not systemd-networkd's: it sets a tunnel up anew when it restarts, and the router then no longer knows
# where the VPS is. The VPSs dial in, and need up to two minutes to notice. `wg set` with the same values changes nothing.
# networkd gives the devices their addresses (network.nix).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.gateway;
  inherit (import ./networks.nix) tunnels;
  sandbox = import ./sandbox.nix;
in
{
  options.mySystem.gateway = {
    tunnelPeers = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = import ./tunnel-keys.nix;
      defaultText = lib.literalMD "the keys in `tunnel-keys.nix`";
      description = "The public key of each VPS.";
    };
    tunnelKeyFiles = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      description = "The file with the private key of each tunnel. Root reads it.";
    };
  };

  config = lib.mkIf config.mySystem.traits.gateway {
    assertions = [
      {
        assertion = lib.attrNames cfg.tunnelKeyFiles == lib.attrNames tunnels;
        message = "mySystem.gateway.tunnelKeyFiles needs exactly ${toString (lib.attrNames tunnels)}.";
      }
    ];
    boot.kernelModules = [ "wireguard" ];

    systemd.services = lib.mapAttrs' (
      name: t:
      let
        device = "wg-${name}";
        peer = cfg.tunnelPeers.${name};
      in
      lib.nameValuePair "gateway-tunnel-${name}" {
        description = "Tunnel to ${name}";
        wantedBy = [ "multi-user.target" ];
        # Stopping it takes nothing down, and a change is made on the device that is there.
        stopIfChanged = false;
        startLimitIntervalSec = 0;
        path = [
          pkgs.iproute2
          pkgs.wireguard-tools
        ];
        script = ''
          ip link show dev ${device} >/dev/null 2>&1 || ip link add dev ${device} mtu 1420 type wireguard
          for other in $(wg show ${device} peers); do
            [ "$other" = ${lib.escapeShellArg peer} ] || wg set ${device} peer "$other" remove
          done
          wg set ${device} listen-port ${toString t.port} private-key ${cfg.tunnelKeyFiles.${name}} \
            peer ${lib.escapeShellArg peer} allowed-ips ${t.peer}/32
        '';
        serviceConfig = sandbox // {
          Type = "oneshot";
          RemainAfterExit = true;
          Restart = "on-failure";
          RestartSec = "5s";
          # Its key is one of the host's secrets.
          InaccessiblePaths = lib.subtractLists [
            "-/run/secrets"
            "-/run/secrets.d"
          ] sandbox.InaccessiblePaths;
          CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_NETLINK"
          ];
        };
      }
    ) tunnels;
  };
}
