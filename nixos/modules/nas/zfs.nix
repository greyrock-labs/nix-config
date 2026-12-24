{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.zfs;
  metricsDir = "/run/zfs-scrub";

  # node-exporter's own ZFS collector has the pools' state, not their scrubs. A resilver takes the scrub's place in `zpool
  # status`, so a pool whose last scan was one has no line until its next scrub.
  scrubMetric = pkgs.writeShellApplication {
    name = "zfs-scrub-metric";
    runtimeInputs = [
      config.boot.zfs.package
      pkgs.jq
    ];
    text = ''
      {
        echo '# HELP zfs_scrub_last_end_timestamp_seconds When the last finished scrub of the pool ended.'
        echo '# TYPE zfs_scrub_last_end_timestamp_seconds gauge'
        echo '# HELP zfs_scrub_last_errors Errors the last finished scrub of the pool found.'
        echo '# TYPE zfs_scrub_last_errors gauge'
        zpool status -j --json-int | jq -r '
          .pools[] | select(.scan_stats.function == "SCRUB" and .scan_stats.state == "FINISHED")
          | "zfs_scrub_last_end_timestamp_seconds{zpool=\"\(.name)\"} \(.scan_stats.end_time)",
            "zfs_scrub_last_errors{zpool=\"\(.name)\"} \(.scan_stats.errors)"'
      } >${metricsDir}/scrub.prom.tmp
      mv ${metricsDir}/scrub.prom.tmp ${metricsDir}/scrub.prom
    '';
  };
in
{
  # The ZFS data pools of the NAS, made by TrueNAS and imported as they are: nothing here changes a pool, so TrueNAS can
  # still import them (docs/servers/nas.md, "Risks and order"). TrueNAS imports with altroot=/mnt, so the datasets'
  # own mountpoints lack the /mnt. Each dataset is therefore mounted by name at /mnt/<dataset> (`zfsutil` allows that for a
  # dataset whose mountpoint is not `legacy`), and `zfs mount -a`, which would mount all of them at /tank and /drone, is
  # off. A dataset that is not listed is not mounted.
  options.mySystem.traits.zfsPools = lib.mkEnableOption "ZFS data pools mounted under /mnt, with scrubs, SMART self-tests and snapshots";

  options.mySystem.zfs.datasets = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options =
          lib.genAttrs
            [
              "hourly"
              "daily"
              "monthly"
            ]
            (
              period:
              lib.mkOption {
                type = lib.types.ints.unsigned;
                default = 0;
                description = "How many ${period} snapshots to keep.";
              }
            );
      }
    );
    default = { };
    example = {
      "tank/media".daily = 14;
    };
    description = "The datasets to mount at /mnt/<dataset>, with the snapshots sanoid keeps of each.";
  };

  config = lib.mkIf config.mySystem.traits.zfsPools {
    assertions = [
      {
        assertion = config.networking.hostId != null;
        message = "mySystem.traits.zfsPools needs networking.hostId: the id the pools were last imported with.";
      }
    ];

    # nofail: without a pool the machine still boots and answers SSH. What needs a dataset says so with RequiresMountsFor
    # and does not start without it.
    boot.supportedFilesystems.zfs = true;
    fileSystems = lib.mapAttrs' (
      dataset: _:
      lib.nameValuePair "/mnt/${dataset}" {
        device = dataset;
        fsType = "zfs";
        options = [
          "zfsutil"
          "nofail"
        ];
      }
    ) cfg.datasets;
    systemd.services.zfs-mount.enable = false;

    services.zfs.autoScrub = {
      enable = true;
      interval = "monthly";
    };

    # Self-tests of every disk: a short one each Sunday at 02:00, a long one on the 15th at 03:00, away from the scrub on the
    # 1st. smartctl-exporter reports what they find.
    services.smartd = {
      enable = true;
      defaults.autodetected = "-a -s (S/../../7/02|L/../15/./03)";
    };

    # Every period is set: sanoid's defaults would keep 48 hourly, 90 daily and 6 monthly snapshots.
    services.sanoid = {
      enable = true;
      datasets = lib.mapAttrs (_: keep: {
        inherit (keep) hourly daily monthly;
        frequently = 0;
        weekly = 0;
        yearly = 0;
        autosnap = true;
        autoprune = true;
      }) (lib.filterAttrs (_: keep: keep.hourly + keep.daily + keep.monthly > 0) cfg.datasets);
    };

    services.prometheus.exporters.node.extraFlags = [ "--collector.textfile.directory=${metricsDir}" ];
    systemd.tmpfiles.rules = [ "d ${metricsDir} 0755 root root -" ];
    systemd.services.zfs-scrub-metric = {
      description = "Write the ZFS scrub metrics";
      after = [ "zfs-import.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe scrubMetric;
      };
    };
    systemd.timers.zfs-scrub-metric = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnCalendar = "*:0/15";
      };
    };
  };
}
