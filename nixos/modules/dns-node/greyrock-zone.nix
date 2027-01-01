{ config, lib, ... }:
let
  cfg = config.mySystem.dnsNode;
  key = "cluster-${config.networking.hostName}";
in
{
  # greyrock.io, copied from the cluster, where external-dns writes it. The copy keeps answering while the cluster is away,
  # and the cluster takes the zone back from here when it has lost it. The key is on the disk (../bind).
  config = lib.mkIf config.mySystem.traits.dnsNode {
    mySystem.bind.keys.${key} = "hosts/${config.networking.hostName}/bind-cluster-tsig";
    services.bind.zones."greyrock.io" = {
      master = false;
      file = "${config.services.bind.directory}/greyrock.io.zone";
      masters = map (address: ''${address} key "${key}"'') cfg.clusterServers;
      # A notification comes from a cluster node's address, so only the key tells who sent it.
      extraConfig = ''
        allow-notify { key "${key}"; };
        allow-transfer { key "${key}"; };
        min-retry-time 60;
      '';
    };
  };
}
