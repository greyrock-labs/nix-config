{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.dns;
  host = config.networking.hostName;
  secrets = config.mySystem.secrets;
  # node-exporter's textfile collector reads the backup's timestamp here (home-ops alert TechnitiumBackupMissing, on
  # instance <host>.internal.greyrock.io:9100), the directory the Fedora host used.
  metricsDir = "/var/lib/node-exporter";
  bucket = "home-ops-technitium-backups";

  # home-ops docker/dns-01/07-backup/backup.sh's run(), unchanged but for the console's address (this host's own, not
  # through the reverse proxy), its bucket from Nix and the loop, which the timer replaces.
  backup = pkgs.writeShellApplication {
    name = "technitium-backup";
    runtimeInputs = with pkgs; [
      age
      coreutils
      curl
      rclone
      unzip
      zip
    ];
    text = ''
      work="$(mktemp -d)"
      trap 'rm -rf -- "''${work}"' EXIT
      object="${host}-$(date -u +%Y%m%dT%H%M%SZ).zip.age"

      curl -fsS -m 300 -o "''${work}/backup.zip" \
        -H "Authorization: Bearer ''${TECHNITIUM_TOKEN}" \
        "http://${cfg.address}:5380/api/settings/backup?authConfig=true&clusterConfig=true&webServiceSettings=true&dnsSettings=true&logSettings=true&zones=true&allowedZones=true&blockedZones=true&apps=true"
      # apps=true copies each app's whole folder: drop the query log database
      # (every query on the network) and the block list caches (downloaded again).
      zip -dq "''${work}/backup.zip" 'apps/Query Logs (Sqlite)/querylogs.db*' 'apps/Advanced Blocking/blocklists/*'
      unzip -tq "''${work}/backup.zip" >/dev/null

      age --encrypt --recipient "''${AGE_RECIPIENT}" -o "''${work}/''${object}" "''${work}/backup.zip"
      rclone copyto "''${work}/''${object}" "b2:${bucket}/''${object}"

      size="$(stat -c %s "''${work}/backup.zip")"
      {
        echo '# HELP technitium_backup_last_success_timestamp_seconds Time of the last Technitium backup uploaded to B2.'
        echo '# TYPE technitium_backup_last_success_timestamp_seconds gauge'
        echo "technitium_backup_last_success_timestamp_seconds $(date +%s)"
        echo '# HELP technitium_backup_last_size_bytes Size of the last Technitium backup before encryption.'
        echo '# TYPE technitium_backup_last_size_bytes gauge'
        echo "technitium_backup_last_size_bytes ''${size}"
      } > ${metricsDir}/technitium_backup.prom.tmp
      mv ${metricsDir}/technitium_backup.prom.tmp ${metricsDir}/technitium_backup.prom
      echo "uploaded ''${object} (''${size} bytes)"
    '';
  };
in
{
  # The nightly Technitium backup to B2 (dns-01 only; dns-02 is a cluster copy, not a backup): home-ops
  # docker/dns-01/07-backup, README "Backups". Every night at 08:15 UTC a Technitium backup (settings, auth, cluster
  # config, zones, allowed and blocked zones, apps; no logs, query log database, stats or block list caches) is encrypted
  # with age and uploaded to B2 as <host>-<UTC time>.zip.age; a night missed while the host was down runs at the next
  # boot. Run one now: `systemctl start technitium-backup`.
  options.mySystem.traits.technitiumBackup = lib.mkEnableOption "the nightly encrypted Technitium backup to B2";

  config = lib.mkIf config.mySystem.traits.technitiumBackup {
    assertions = [
      {
        assertion = config.mySystem.traits.dns && config.mySystem.traits.nodeExporter;
        message = "mySystem.traits.technitiumBackup needs mySystem.traits.dns and mySystem.traits.nodeExporter (its timestamp metric).";
      }
    ];

    users.users.technitium-backup = {
      isSystemUser = true;
      group = "technitium-backup";
    };
    users.groups.technitium-backup = { };
    systemd.tmpfiles.rules = [ "d ${metricsDir} 0755 technitium-backup technitium-backup -" ];

    services.prometheus.exporters.node.extraFlags = [ "--collector.textfile.directory=${metricsDir}" ];

    systemd.services.technitium-backup = {
      description = "Technitium backup to B2";
      wants = [
        "network-online.target"
        "technitium-dns-server.service"
      ];
      after = [
        "network-online.target"
        "technitium-dns-server.service"
      ];
      # rclone reads its B2 remote from these and the secret's RCLONE_CONFIG_B2_* variables.
      environment = {
        RCLONE_CONFIG_B2_TYPE = "s3";
        RCLONE_CONFIG_B2_PROVIDER = "Other";
        RCLONE_CONFIG_B2_NO_CHECK_BUCKET = "true";
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe backup;
        EnvironmentFile = secrets.technitium-backup-env.path;
        User = "technitium-backup";
        Group = "technitium-backup";
        ReadWritePaths = [ metricsDir ];
        PrivateTmp = true;
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };

    systemd.timers.technitium-backup = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*-*-* 08:15:00 UTC";
        Persistent = true;
      };
    };

    # The paths home-ops docker/dns-01/.doco-cd.yaml read for the backup, all under kv/hosts/<host>/: the API token of the
    # Technitium user `backup` (Settings: View and Delete, which the backup API needs), the age recipient (the private
    # key is only in the owner's 1Password), and the B2 key limited to the bucket. Read by systemd (EnvironmentFile),
    # so root-only. The oneshot waits for the first render, and a changed file does not start it.
    mySystem.secrets.technitium-backup-env = {
      values = {
        token = {
          path = "hosts/${host}/technitium-backup";
          key = "token";
        };
        recipient = {
          path = "hosts/${host}/technitium-backups-age";
          key = "public_key";
        };
      }
      // lib.genAttrs [ "access_key_id" "secret_access_key" "endpoint" "region" ] (key: {
        path = "hosts/${host}/backblaze-b2-technitium-backups";
        inherit key;
      });
      content = v: ''
        TECHNITIUM_TOKEN=${v.token}
        AGE_RECIPIENT=${v.recipient}
        RCLONE_CONFIG_B2_ACCESS_KEY_ID=${v.access_key_id}
        RCLONE_CONFIG_B2_SECRET_ACCESS_KEY=${v.secret_access_key}
        RCLONE_CONFIG_B2_ENDPOINT=${v.endpoint}
        RCLONE_CONFIG_B2_REGION=${v.region}
      '';
      units = [ "technitium-backup.service" ];
    };
  };
}
