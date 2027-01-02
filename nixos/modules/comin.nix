{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  # comin records a switch in its own profile, /nix/var/nix/profiles/system-profiles/comin (hard-coded in comin),
  # and leaves the system profile at the last generation built by hand; a boot loader that reads only that one booted it after a
  # reboot (lanzaboote, used until 2026-12-27). After a deployment from main that switched the running system to
  # what comin's profile points at, this sets the system profile to it too and installs the boot entries again, so the
  # deployed system is the default at the next boot. A testing-branch deployment (`test`, profile untouched), a failed
  # one, or one already in the system profile does nothing. comin passes no out path to the hook, hence the links.
  bootEntry = pkgs.writeShellScript "comin-boot-entry" ''
    set -eu
    [ "''${COMIN_STATUS:-}" != failed ] || exit 0
    [ "''${COMIN_GIT_REF:-}" = origin/main ] || exit 0
    out=$(${pkgs.coreutils}/bin/readlink -f /nix/var/nix/profiles/system-profiles/comin)
    [ "$out" = "$(${pkgs.coreutils}/bin/readlink -f /run/current-system)" ] || exit 0
    [ "$out" != "$(${pkgs.coreutils}/bin/readlink -f /nix/var/nix/profiles/system)" ] || exit 0
    ${config.nix.package}/bin/nix-env --profile /nix/var/nix/profiles/system --set "$out"
    "$out/bin/switch-to-configuration" boot
  '';

  metricsDir = "/run/comin-stuck";
  # comin drops a commit that arrives while the previous one still builds: it cancels that build and never evaluates the new
  # commit, with nothing failed in its own metrics (all four VPSs, 2026-12-23; `systemctl restart comin` starts it again, and so
  # does the next commit). Stuck is: the commit fetched is not the one last evaluated, and nothing is evaluating or building. The
  # commit deployed is no measure, because comin does not deploy a commit that changes nothing on the host.
  stuckMetric = pkgs.writeShellApplication {
    name = "comin-stuck-metric";
    runtimeInputs = [
      config.services.comin.package
      pkgs.jq
    ];
    text = ''
      stuck=$(comin status --json | jq -r '
        (.fetcher.git_repository_status.selected_commit_id // "") as $fetched
        | (.builder.generation.source.git.selected_commit_id // "") as $evaluated
        | if $fetched != "" and $fetched != $evaluated and (.builder.is_evaluating or .builder.is_building | not)
          then 1 else 0 end')
      {
        echo '# HELP nixos_comin_stuck Whether comin has fetched a commit that it does not evaluate (1) or not (0).'
        echo '# TYPE nixos_comin_stuck gauge'
        echo "nixos_comin_stuck $stuck"
      } >${metricsDir}/comin.prom.tmp
      mv ${metricsDir}/comin.prom.tmp ${metricsDir}/comin.prom
    '';
  };
in
{
  options.mySystem.comin.deployDelay = lib.mkOption {
    type = lib.types.ints.unsigned;
    default = 0;
    example = 1800;
    description = ''
      Seconds comin waits between building a new commit and switching to it. Hosts that back each other up get
      different values, so a merge never restarts both at once and a bad one shows on the first before it reaches the
      second. A newer commit starts the wait again; `comin confirmation accept` on the host ends it.
    '';
  };

  options.mySystem.comin.deployAt = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "*-*-* 04:00:00";
    description = ''
      When comin may switch to what it has built (systemd calendar time), instead of at once or after a delay.
      `comin confirmation accept` on the host does it at any time.
    '';
  };

  options.mySystem.comin.acceptCondition = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    description = ''
      A command that has to succeed at `deployAt`, or the switch waits for the next time. A switch that is refused only by its
      own checks is not tried again by comin.
    '';
  };

  # The comin NixOS module itself comes from the comin flake input (flake.nix, mkSystem).
  config = lib.mkIf config.mySystem.traits.comin {
    # Pulls main of the repository on GitHub (public, so no token) every minute and switches to it: a merged pull
    # request reaches the machine at its next poll, mostly as downloads, because CI builds the configuration and
    # pushes it to the cache (nixos/global.nix). It builds what flake.lock on main pins and never updates inputs
    # itself; those arrive through Renovate's pull requests. comin also polls `testing-<hostname>` (its default
    # testing branch) and applies that with `switch-to-configuration test`, so a staged change survives no reboot.
    # It never reboots: a new kernel or initrd waits for a reboot (nixos/modules/reboot.nix), and `comin status` says
    # "Need to reboot". `comin status` shows the deployed commit; `journalctl -u comin` shows the runs.
    services.comin = {
      enable = true;
      # comin evaluates nixosConfigurations.<hostname>; the flake names each configuration after its host
      # (flake.nix, `nixosConfigurations`), which is comin's default.
      remotes = [
        {
          name = "origin";
          url = "https://github.com/greyrock-labs/nix-config.git";
          branches.main.name = "main";
        }
      ];
      postDeploymentCommand = bootEntry;
      # Applies to the testing branch too.
      deployConfirmer =
        if config.mySystem.comin.deployAt != null then
          { mode = "manual"; }
        else
          lib.mkIf (config.mySystem.comin.deployDelay > 0) {
            mode = "auto";
            autoconfirm_duration = config.mySystem.comin.deployDelay;
          };
      # Plasma keeps a notification in its history (the bell in the system tray) only when it names an installed
      # desktop entry; comin's notifications named none, so they were gone once the popup closed (tested on Plasma
      # 6.8.4: a test notification without the hint never reached the history, the same with a hidden desktop entry
      # did). The patch makes `comin desktop` send them with notify-send and the hint `desktop-entry: comin`, and the
      # hidden entry below is what it names.
      package = inputs.comin.packages.${pkgs.stdenv.hostPlatform.system}.comin.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ../../pkgs/comin/notification-history.patch ];
      });
      # Desktop notifications of each deployment, on machines with a graphical session.
      desktop.enable = config.mySystem.desktop.plasma.enable;
      # The exporter listens on every interface on port 4243 (comin's defaults); `exporter.openFirewall` stays
      # false because it would open the port to everyone; only the scrapers are admitted (below).
    };
    environment.systemPackages = lib.mkIf config.services.comin.desktop.enable [
      (pkgs.makeDesktopItem {
        name = "comin";
        desktopName = "comin";
        comment = "Deployment notifications from comin";
        exec = "comin status";
        icon = "system-software-update";
        noDisplay = true;
      })
    ];
    # The cluster Prometheus scrapes comin's exporter (home-ops
    # kubernetes/apps/observability/kube-prometheus-stack/app/scrapeconfigs/comin.yaml); its port is open to the
    # scrapers only (nixos/modules/monitoring.nix).
    mySystem.monitoring.ports = [ config.services.comin.exporter.port ];

    # home-ops alert CominStuck, through node-exporter.
    services.prometheus.exporters.node.extraFlags = [ "--collector.textfile.directory=${metricsDir}" ];
    systemd.tmpfiles.rules = [ "d ${metricsDir} 0755 root root -" ];
    systemd.services.comin-stuck = {
      description = "Write the comin-stuck metric";
      after = [ "comin.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe stuckMetric;
      };
    };
    systemd.services.comin-accept = lib.mkIf (config.mySystem.comin.deployAt != null) {
      description = "Switch to what comin has built";
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${lib.getExe config.services.comin.package} confirmation accept";
        ExecCondition = lib.mkIf (
          config.mySystem.comin.acceptCondition != null
        ) config.mySystem.comin.acceptCondition;
      };
    };
    systemd.timers.comin-accept = lib.mkIf (config.mySystem.comin.deployAt != null) {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = config.mySystem.comin.deployAt;
        AccuracySec = "1min";
      };
    };
    systemd.timers.comin-stuck = {
      wantedBy = [ "timers.target" ];
      timerConfig.OnCalendar = "*:2/5";
    };
  };
}
