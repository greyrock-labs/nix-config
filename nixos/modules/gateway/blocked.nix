# Blocked addresses: Spamhaus DROP for every network, China's and Russia's ranges between the internet and the cluster. In a table
# of its own, which the firewall leaves alone.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  addresses = import ../../addresses.nix;
  networks = import ./networks.nix;
  service = {
    path = [ pkgs.nftables ];
    environment = {
      SPAMHAUS_URL = lib.mkDefault "https://www.spamhaus.org/drop";
      COUNTRY_URL = lib.mkDefault "https://www.ipdeny.com/ipblocks/data/countries";
      # Seconds after a fetch that worked, and after one that failed, in which a start fetches nothing. Spamhaus wants an hour.
      REFRESH = lib.mkDefault "82800";
      RETRY = lib.mkDefault "3600";
      COUNTRIES = "cn ru";
      # A pod's packets have its node's address here.
      CLUSTER = toString [
        addresses.k8s-01
        addresses.k8s-02
        addresses.k8s-03
      ];
      NEEDED = toString (map (t: "${t.endpoint}/32") (lib.attrValues networks.tunnels));
      WAN = networks.wan;
    };
    serviceConfig = import ./sandbox.nix // {
      Type = "oneshot";
      CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
        "AF_NETLINK"
      ];
      StateDirectory = "gateway-blocked";
      MemoryMax = "512M";
    };
  };
  run = mode: "${pkgs.python3}/bin/python3 ${./blocked.py} ${mode}";
in
{
  config = lib.mkIf config.mySystem.traits.gateway {
    systemd.services.gateway-blocked = lib.recursiveUpdate service {
      description = "Block the addresses of the last good lists";
      wantedBy = [ "multi-user.target" ];
      before = [ "gateway-wan.service" ];
      serviceConfig = {
        RemainAfterExit = true;
        ExecStart = run "restore";
      };
    };
    systemd.services.gateway-blocked-update = lib.recursiveUpdate service {
      description = "Fetch the lists of blocked addresses";
      after = [ "gateway-blocked.service" ];
      serviceConfig = {
        ExecStart = run "update";
        TimeoutStartSec = "5min";
      };
    };
    systemd.timers.gateway-blocked-update = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        # The script decides whether it is time. Restart= would do for a retry, but a switch fails while a unit waits for one.
        OnBootSec = "5min";
        OnUnitInactiveSec = "65min";
        RandomizedDelaySec = "10min";
      };
    };
  };
}
