{
  config,
  lib,
  pkgs,
  ...
}:
{
  # A zone of the node's own, by which dnsdist and shared-address.sh see whether BIND answers. Not one of the copied zones:
  # those expire when the router has been away for four weeks, on all nodes at once.
  config = lib.mkIf config.mySystem.traits.dnsNode {
    services.bind.zones."bind-check.internal.greyrock.io" = {
      master = true;
      file = pkgs.writeText "bind-check.zone" ''
        $TTL 5
        @ IN SOA localhost. hostmaster.greyrock.io. 1 900 60 2419200 5
        @ IN NS localhost.
        @ IN A 192.0.2.56
      '';
    };
  };
}
