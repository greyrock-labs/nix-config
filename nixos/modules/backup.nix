{ config, lib, ... }:
let
  cfg = config.mySystem;
in
{
  options.mySystem.backup.home.extraExclude = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    example = [ "/home/*/VirtualBox VMs" ];
    description = "restic exclude patterns for this host, added to the ones every machine skips.";
  };

  config = lib.mkIf cfg.traits.homeBackup {
    # A restic snapshot of /home to this machine's own bucket on the NAS's S3 service, once a day; a run missed
    # while the machine was off happens at the next boot. Nothing private is in this repository: the repository
    # URL, its password and the bucket's S3 keys are in a root-only environment file written once from this
    # machine's own OpenBao paths (docs/backup.md). Until that file exists the unit fails at each run.
    # `systemctl start restic-backups-home` runs it at once; `sudo restic-home snapshots` lists the snapshots.
    services.restic.backups.home = {
      environmentFile = "/etc/restic/home.env";
      # Creates the repository in the empty bucket on the first run.
      initialize = true;
      paths = [ "/home" ];
      exclude = [
        # Regenerable or synced elsewhere, as in the one-time migration archive.
        "/home/*/.cache"
        "/home/*/.local/share/Steam"
        "/home/*/.local/share/Trash"
        "/home/*/.rustup"
        "/home/*/.cargo/registry"
        "/home/*/.nuget"
        "/home/*/go"
        "/home/*/.local/share/mise/installs"
        "/home/*/Documents"
        "/home/*/Downloads"
      ]
      ++ cfg.backup.home.extraExclude;
      # Directories marked with CACHEDIR.TAG (build caches) are skipped too, and any directory the user marks with
      # an empty .do-not-backup file (docs/backup.md).
      extraBackupArgs = [
        "--exclude-caches"
        "--exclude-if-present=.do-not-backup"
      ];
      pruneOpts = [
        "--keep-daily 7"
        "--keep-weekly 4"
        "--keep-monthly 6"
      ];
      # Reads back a random 1% of the stored data after each run, so a damaged repository shows up as a failed unit.
      checkOpts = [ "--read-data-subset=1%" ];
      timerConfig = {
        OnCalendar = "daily";
        Persistent = true;
        RandomizedDelaySec = "1h";
      };
    };

    # Out of the way of games and the desktop: lowest CPU and disk priority.
    systemd.services.restic-backups-home.serviceConfig = {
      Nice = 19;
      CPUSchedulingPolicy = "idle";
      IOSchedulingClass = "idle";
    };
  };
}
