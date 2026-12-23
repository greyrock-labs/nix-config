{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.autoReboot;
  auto = cfg.schedule != null;
  # Its own directory, on tmpfs so a boot clears it: /var/lib/node-exporter belongs to the Technitium backup on dns-01.
  metricsDir = "/run/reboot-required";

  metric = pkgs.writeShellScript "reboot-required-metric" ''
    set -eu
    needed=0
    [ "$(readlink -f /run/booted-system/kernel)" = "$(readlink -f /run/current-system/kernel)" ] || needed=1
    {
      echo '# HELP nixos_reboot_required Whether the deployed kernel differs from the running one (1) or not (0).'
      echo '# TYPE nixos_reboot_required gauge'
      echo "nixos_reboot_required{auto=\"${lib.boolToString auto}\"} $needed"
    } >${metricsDir}/reboot.prom.tmp
    mv ${metricsDir}/reboot.prom.tmp ${metricsDir}/reboot.prom
  '';

  # Every reason not to reboot ends the run with exit code 0 and a line in the journal: the next scheduled night tries
  # again, and the alert says when that keeps failing.
  reboot = pkgs.writeShellApplication {
    name = "auto-reboot";
    runtimeInputs = [
      config.systemd.package
      pkgs.coreutils
      pkgs.util-linux
    ];
    text = ''
      skip() { echo "no reboot: $1"; exit 0; }

      if [ "$(readlink -f /run/booted-system/kernel)" = "$(readlink -f /run/current-system/kernel)" ]; then
        skip "the running kernel is the deployed one"
      fi
      # Held until the end, so no deployment is interrupted and none starts.
      mkdir -p /run/nixos
      exec 9>/run/nixos/switch-to-configuration.lock
      flock -n 9 || skip "a deployment is running"
      # A testing branch leaves the boot default alone: a reboot would drop it and come back with the old kernel.
      if [ "$(readlink -f /nix/var/nix/profiles/system)" != "$(readlink -f /run/current-system)" ]; then
        skip "the running system is not the one that boots next"
      fi

      ${lib.concatStrings (
        lib.mapAttrsToList (name: check: ''
          ${check} || skip "check ${name} failed"
        '') cfg.checks
      )}
      echo "rebooting for $(readlink -f /run/current-system/kernel)"
      systemctl reboot
    '';
  };
in
{
  options.mySystem.autoReboot = {
    schedule = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "*-*-02/2 04:30:00";
      description = ''
        When the server may reboot itself (systemd calendar time), which it does only if a new kernel waits. Null never
        reboots; home-ops alerts instead (NixosRebootRequired). The two hosts of a pair get even (`02/2`) and odd (`01/2`)
        days of the month, so they never share a night, and a security fix waits at most 3 days.
      '';
    };
    checks = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = { };
      description = "Programs that must all exit with 0 before the server reboots itself, by name.";
    };
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = auto -> config.mySystem.traits.server && config.mySystem.traits.nodeExporter;
          message = "mySystem.autoReboot.schedule is for servers with the nodeExporter trait (its alert needs the metric).";
        }
      ];
    }

    # comin has a metric of its own (comin_need_to_reboot), but it starts at 0 whenever comin restarts, also when a reboot
    # is still due. This one compares the kernels every 5 minutes.
    (lib.mkIf config.mySystem.traits.nodeExporter {
      services.prometheus.exporters.node.extraFlags = [ "--collector.textfile.directory=${metricsDir}" ];
      systemd.tmpfiles.rules = [ "d ${metricsDir} 0755 root root -" ];
      systemd.services.reboot-required = {
        description = "Write the reboot-required metric";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = metric;
        };
      };
      systemd.timers.reboot-required = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "1min";
          OnCalendar = "*:0/5";
        };
      };
    })

    (lib.mkIf auto {
      systemd.services.auto-reboot = {
        description = "Reboot into a new kernel when one waits";
        # A deployment that changes this unit must not run it.
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe reboot;
        };
      };
      # Not persistent: a night missed while the server was off is skipped, never made up at a random hour.
      systemd.timers.auto-reboot = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.schedule;
          AccuracySec = "1min";
        };
      };
    })
  ];
}
