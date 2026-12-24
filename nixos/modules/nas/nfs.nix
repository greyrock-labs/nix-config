{ config, lib, ... }:
let
  cfg = config.mySystem.nfs;
  addresses = import ../../addresses.nix;
in
{
  # NFS exports for the cluster (trait `nfsServer`). Every client user becomes the export's own user, as TrueNAS did it
  # (`all_squash`). NFSv4 only: the cluster mounts with 4.2 (home-ops kubernetes/talos/cluster.yaml.j2) and the NAS counted no
  # NFSv3 request in a week, so port 2049 is the only one open, to the clients alone.
  options.mySystem.traits.nfsServer = lib.mkEnableOption "NFSv4 exports for the cluster nodes";

  options.mySystem.nfs = {
    clients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        addresses.kerfuffle
        addresses.k8s-02
        addresses.k8s-03
      ];
      defaultText = lib.literalMD "the cluster nodes in `nixos/addresses.nix`";
      description = "Addresses that may mount the exports.";
    };
    exports = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            mountPoint = lib.mkOption {
              type = lib.types.str;
              example = "/mnt/tank/apps";
              description = "The mount the path is on; without it nothing is exported, so no client writes to the system disk.";
            };
            uid = lib.mkOption {
              type = lib.types.ints.unsigned;
              description = "The user every client user becomes.";
            };
            gid = lib.mkOption {
              type = lib.types.ints.unsigned;
              description = "The group every client user becomes.";
            };
          };
        }
      );
      default = { };
      description = "The exports, by path.";
    };
  };

  config = lib.mkIf config.mySystem.traits.nfsServer {
    services.nfs = {
      settings.nfsd = {
        threads = 12;
        vers3 = false;
      };
      server = {
        enable = true;
        exports = lib.concatStrings (
          lib.mapAttrsToList (
            path: e:
            let
              options = lib.concatStringsSep "," [
                "rw"
                "sync"
                "no_subtree_check"
                "all_squash"
                "anonuid=${toString e.uid}"
                "anongid=${toString e.gid}"
                "mountpoint=${e.mountPoint}"
              ];
            in
            "${path} ${lib.concatMapStringsSep " " (c: "${c}(${options})") cfg.clients}\n"
          ) cfg.exports
        );
      };
    };
    systemd.services.nfs-server.unitConfig.RequiresMountsFor = lib.attrNames cfg.exports;

    networking.firewall.extraCommands = lib.concatMapStrings (c: ''
      iptables -A nixos-fw -p tcp -s ${c} --dport 2049 -j nixos-fw-accept
    '') cfg.clients;
  };
}
