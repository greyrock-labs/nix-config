# office-crs309's part of the provider's IPv6 prefix, for VLANs 10 and 20: docs/servers/gateway.md, "IPv6".
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.gateway;
  networks = import ./networks.nix;
  inherit (networks) transit;
  directory = "/run/gateway-prefix";
in
{
  options.mySystem.gateway.switchDuid = lib.mkOption {
    type = lib.types.str;
    example = "00:03:00:01:00:00:5e:00:53:01";
    description = "The DUID office-crs309 asks for its prefix with. Only it gets one.";
  };

  config = lib.mkIf config.mySystem.traits.gateway {
    systemd.services.gateway-prefix = {
      description = "Keep office-crs309's part of the provider's IPv6 prefix";
      wantedBy = [ "multi-user.target" ];
      after = [ "systemd-networkd.service" ];
      startLimitIntervalSec = 0;
      path = [
        config.systemd.package
        pkgs.iproute2
      ];
      environment = {
        WAN = networks.wan;
        TRANSIT = transit.interface;
        SWITCH_ADDRESS = transit.switchUla;
        SWITCH_DUID = cfg.switchDuid;
        LINK_SUBNET = "fdc0:ffee:215:fe::/64";
      };
      serviceConfig = {
        ExecStart = "${pkgs.python3}/bin/python3 ${./prefix.py}";
        Restart = "always";
        RestartSec = "5s";
        # Kea's directory too; kept when this restarts.
        RuntimeDirectory = "gateway-prefix";
        RuntimeDirectoryPreserve = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
        MemoryMax = "128M";
      };
    };

    systemd.services.gateway-prefix-server = {
      description = "DHCPv6 server for office-crs309's prefix";
      # Started by gateway-prefix, which writes its configuration.
      after = [ "systemd-networkd.service" ];
      unitConfig.ConditionPathExists = "${directory}/kea-dhcp6.json";
      startLimitIntervalSec = 0;
      environment = {
        KEA_PIDFILE_DIR = "/run/gateway-prefix-server";
        KEA_LOCKFILE_DIR = "/run/gateway-prefix-server";
        # Its own DUID, by which the switch knows it again after a restart.
        KEA_DHCP_DATA_DIR = "/var/lib/gateway-prefix-server";
      };
      serviceConfig = import ./sandbox.nix // {
        ExecStart = "${pkgs.kea}/bin/kea-dhcp6 -c ${directory}/kea-dhcp6.json";
        Restart = "always";
        RestartSec = "5s";
        RuntimeDirectory = "gateway-prefix-server";
        StateDirectory = "gateway-prefix-server";
        CapabilityBoundingSet = [
          "CAP_NET_BIND_SERVICE"
          "CAP_NET_RAW"
        ];
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
        ];
        MemoryMax = "256M";
      };
    };
  };
}
