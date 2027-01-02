# For a machine that nobody sits at: a hang ends in a restart, and a system that fails to start three times gives way to the one
# before it. systemd-boot counts (https://systemd.io/AUTOMATIC_BOOT_ASSESSMENT/); Limine cannot.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.boot.fallback;
  tries = 3;
  # systemd-boot sets this for a system whose starts it still counts. One that has started before stays up, so that it can be
  # repaired.
  counted = "/sys/firmware/efi/efivars/LoaderBootCountPath-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f";
  watchdog = {
    RuntimeWatchdogSec = "30s";
    RebootWatchdogSec = "5min";
  };
  # A shell that nobody sits at is no running system, also in one that has started before.
  emergencyRestart = {
    description = "Restart when nobody repairs it (systemctl stop emergency-restart.timer keeps the shell)";
    wantedBy = [ "emergency.target" ];
    unitConfig.DefaultDependencies = false;
    timerConfig = {
      OnActiveSec = cfg.deadline;
      AccuracySec = "1s";
      Unit = "reboot.target";
    };
  };
in
{
  options.mySystem.boot.fallback = {
    enable = lib.mkEnableOption "a restart after a hang, and the system before when a new one fails to start three times";
    units = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "multi-user.target" ];
      description = "The units that run when a system has started.";
    };
    deadline = lib.mkOption {
      type = lib.types.ints.positive;
      default = 600;
      description = "Seconds a system that has never started gets until all of them run. Then the machine restarts.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.boot.loader.systemd-boot.enable || config.boot.lanzaboote.enable;
        message = "mySystem.boot.fallback needs systemd-boot, which alone counts failed starts.";
      }
    ];
    boot.lanzaboote.bootCounting.initialTries = tries;
    boot.loader.systemd-boot.bootCounting = {
      enable = true;
      inherit tries;
    };
    # Only what this waits for decides whether the start counts as a good one.
    systemd.services.started = {
      description = "Whether the system has started";
      requiredBy = [ "boot-complete.target" ];
      before = [ "boot-complete.target" ];
      restartIfChanged = false;
      path = [ config.systemd.package ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        TimeoutStartSec = "infinity";
      };
      script = ''
        end=$((SECONDS + ${toString cfg.deadline}))
        running() {
          for unit in ${lib.escapeShellArgs cfg.units}; do
            systemctl is-active --quiet "$unit" || { missing=$unit; return 1; }
          done
        }
        until running; do
          if [ -e ${counted} ] && [ "$SECONDS" -gt "$end" ]; then
            echo "$missing does not run; restarting, and after ${toString tries} such starts into the system before"
            systemctl reboot
            sleep infinity
          fi
          sleep 2
        done
      '';
    };

    systemd.settings.Manager = watchdog;
    boot.initrd.systemd.settings.Manager = watchdog;
    boot.kernel.sysctl = {
      "kernel.panic" = 10;
      "kernel.panic_on_oops" = 1;
    };
    # The same before the settings above are read.
    boot.kernelParams = [
      "panic=10"
      "oops=panic"
    ];
    systemd.timers.emergency-restart = emergencyRestart;
    # In the initrd at once: reboot.target ends the job that the switch to the real root waits for, which then goes ahead and takes
    # the restart's place.
    boot.initrd.systemd.services.restart-now = {
      description = "Restart at once";
      unitConfig = {
        DefaultDependencies = false;
        SuccessAction = "reboot-force";
      };
      serviceConfig.Type = "oneshot";
    };
    boot.initrd.systemd.timers.emergency-restart = lib.recursiveUpdate emergencyRestart {
      timerConfig.Unit = "restart-now.service";
    };
    # The same for an initrd that waits for something, such as a passphrase because the TPM does not open the disk.
    boot.initrd.systemd.timers.start-deadline = {
      description = "Restart when the disk is not there in time";
      wantedBy = [ "initrd.target" ];
      conflicts = [ "initrd-switch-root.target" ];
      before = [ "initrd-switch-root.target" ];
      unitConfig = {
        DefaultDependencies = false;
        ConditionPathExists = counted;
      };
      timerConfig = {
        OnActiveSec = cfg.deadline;
        AccuracySec = "1s";
        Unit = "restart-now.service";
      };
    };
  };
}
