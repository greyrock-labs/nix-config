{ config, lib, ... }:
let
  addresses = import ../addresses.nix;
  cfg = config.mySystem.monitoring;
in
{
  # Prometheus exporters scraped by the cluster Prometheus (home-ops
  # kubernetes/apps/observability/kube-prometheus-stack/app/scrapeconfigs/). Its scrapes leave from the address of the
  # Talos node it runs on, so each exporter's port is open to the cluster nodes only.
  options.mySystem.monitoring = {
    scrapers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        addresses.kerfuffle
        addresses.k8s-02
        addresses.k8s-03
      ];
      defaultText = lib.literalMD "the cluster nodes in `nixos/addresses.nix`";
      description = "Addresses the cluster Prometheus scrapes from.";
    };
    interface = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "wg-home";
      description = ''
        The interface the scrapes arrive on, when only one may carry them (a VPS is scraped over its tunnel home). Null
        admits the scrapers on any interface.
      '';
    };
    ports = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [ ];
      description = "TCP ports of exporters on this machine, opened in the firewall to the scrapers only.";
    };
  };

  options.mySystem.traits = {
    nodeExporter = lib.mkEnableOption "node-exporter on port 9100";
    smartctlExporter = lib.mkEnableOption "smartctl-exporter on port 9633";
    zfsExporter = lib.mkEnableOption "zfs_exporter on port 9134";
  };

  config = lib.mkMerge [
    # Run by the NixOS iptables firewall before its final refuse rule; the chain is rebuilt on every reload.
    (lib.mkIf (cfg.ports != [ ]) {
      networking.firewall.extraCommands = lib.concatMapStrings (
        port:
        lib.concatMapStrings (addr: ''
          iptables -A nixos-fw ${
            lib.optionalString (cfg.interface != null) "-i ${cfg.interface} "
          }-p tcp -s ${addr} --dport ${toString port} -j nixos-fw-accept
        '') cfg.scrapers
      ) cfg.ports;
    })

    # Scraped as <host>:9100 (scrapeconfigs/node-exporter.yaml).
    (lib.mkIf config.mySystem.traits.nodeExporter {
      services.prometheus.exporters.node.enable = true;
      mySystem.monitoring.ports = [ config.services.prometheus.exporters.node.port ];
    })

    # Scraped as <host>:9633 (scrapeconfigs/smartctl-exporter.yaml); it finds the disks itself.
    (lib.mkIf config.mySystem.traits.smartctlExporter {
      services.prometheus.exporters.smartctl.enable = true;
      mySystem.monitoring.ports = [ config.services.prometheus.exporters.smartctl.port ];
    })

    # Scraped as <host>:9134 (scrapeconfigs/zfs-exporter.yaml): the space of every pool and dataset, which node-exporter's
    # ZFS collector lacks. The filesystem properties are the exporter's defaults plus compressratio and usedbysnapshots.
    (lib.mkIf config.mySystem.traits.zfsExporter {
      services.prometheus.exporters.zfs = {
        enable = true;
        extraFlags = [
          "--properties.dataset-filesystem=available,compressratio,logicalused,quota,referenced,used,usedbydataset,usedbysnapshots,written"
        ];
      };
      mySystem.monitoring.ports = [ config.services.prometheus.exporters.zfs.port ];
    })
  ];
}
