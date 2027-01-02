# CAKE on the provider's line, both ways and fair between devices. After zariel's qos.nix.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.gateway.shaping;
  inherit (import ./networks.nix) wan;
  tc = lib.getExe' pkgs.iproute2 "tc";
  device = name: "sys-subsystem-net-devices-${name}.device";
  apply = pkgs.writeShellScript "gateway-shaping" ''
    set -eu
    ${tc} qdisc replace dev ${wan} root cake bandwidth ${toString cfg.upload}mbit dual-srchost nat rtt 20ms
    ${tc} qdisc replace dev ifb0 root cake bandwidth ${toString cfg.download}mbit dual-dsthost nat ingress rtt 20ms
    ${tc} qdisc replace dev ${wan} handle ffff: ingress
    ${tc} filter replace dev ${wan} parent ffff: protocol all pref 10 matchall action mirred egress redirect dev ifb0
  '';
in
{
  options.mySystem.gateway.shaping = {
    enable = lib.mkEnableOption "CAKE on the provider's line";
    upload = lib.mkOption {
      type = lib.types.ints.positive;
      description = "Limit in Mbit/s, just below what the line measures: the router sends at 10G into a slower port.";
    };
    download = lib.mkOption {
      type = lib.types.ints.positive;
      description = "Limit in Mbit/s, just below what the line measures.";
    };
  };

  config = lib.mkIf (config.mySystem.traits.gateway && cfg.enable) {
    # What comes in is limited on its way through this device.
    systemd.network.netdevs."20-ifb0".netdevConfig = {
      Name = "ifb0";
      Kind = "ifb";
    };
    systemd.network.networks."30-ifb0" = {
      matchConfig.Name = "ifb0";
      networkConfig.LinkLocalAddressing = "no";
      linkConfig.RequiredForOnline = "no";
    };
    systemd.services.gateway-shaping = {
      description = "CAKE on the provider's line";
      bindsTo = map device [
        wan
        "ifb0"
      ];
      after = map device [
        wan
        "ifb0"
      ];
      wantedBy = map device [
        wan
        "ifb0"
      ];
      startLimitIntervalSec = 0;
      serviceConfig = import ./sandbox.nix // {
        Type = "oneshot";
        RemainAfterExit = true;
        Restart = "on-failure";
        RestartSec = "2s";
        CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_NETLINK"
        ];
        ExecStart = apply;
        # Or what comes in would go to a device that is gone, and what goes out would keep its limit.
        ExecStopPost = [
          "-${tc} qdisc del dev ${wan} ingress"
          "-${tc} qdisc del dev ${wan} root"
          "-${tc} qdisc del dev ifb0 root"
        ];
      };
    };
  };
}
