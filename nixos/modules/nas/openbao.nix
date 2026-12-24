{
  config,
  lib,
  pkgs,
  ...
}:
let
  addresses = import ../../addresses.nix;
  secrets = config.mySystem.openbaoAgent.secrets;
  # The seal's token and the unlocker's CA from the owner's 1Password (vault OpenBao: the token in `Unlocker dns-01 - seal
  # token`, `Unseal CA - certificate`), placed at install and never from OpenBao, which cannot unseal without them. The
  # token file has no trailing newline: OpenBao refuses a token with one. Root-only; systemd hands them to the units.
  sealDir = "/var/lib/openbao-seal";
  credentials = "/run/credentials/openbao.service";
  stateDir = "/mnt/tank/apps/openbao";
  apiAddress = "${addresses.nasServices}:8200";
  metricsPort = 9201;
  unlocker = "${addresses.dns-01.address}:8200";
  metricsDir = "/var/lib/openbao-backup-metrics";
  bucket = "home-ops-openbao-backups";

  # home-ops docker/nas/07-openbao/backup.sh; the timer replaces its loop.
  backup = pkgs.writeShellApplication {
    name = "openbao-backup";
    runtimeInputs = with pkgs; [
      age
      coreutils
      curl
      gzip
      openssl
      rclone
    ];
    text = ''
      # The certificate the unlocker serves, verified against the pinned CA as the seal does. Prometheus cannot reach the
      # unlocker's API, which admits only this host.
      unlocker_cert() {
        local not_after
        not_after="$(openssl s_client -connect ${unlocker} -CAfile "''${CREDENTIALS_DIRECTORY}/unseal-ca.crt" \
            -verify_return_error </dev/null 2>/dev/null |
          openssl x509 -noout -enddate -dateopt iso_8601)" || return 1
        not_after="''${not_after#notAfter=}"
        {
          echo "# HELP openbao_unseal_tls_not_after_seconds When the OpenBao unlocker's TLS certificate expires."
          echo '# TYPE openbao_unseal_tls_not_after_seconds gauge'
          echo "openbao_unseal_tls_not_after_seconds $(date -d "''${not_after}" +%s)"
        } >${metricsDir}/openbao_unseal_tls.prom.tmp
        mv ${metricsDir}/openbao_unseal_tls.prom.tmp ${metricsDir}/openbao_unseal_tls.prom
        echo "unlocker certificate valid until ''${not_after}"
      }
      unlocker_cert || echo "unlocker certificate check failed" >&2

      work="$(mktemp -d)"
      trap 'rm -rf -- "''${work}"' EXIT
      object="nas-$(date -u +%Y%m%dT%H%M%SZ).snap.age"
      # In a file, not on curl's command line, where every process could read it.
      printf 'X-Vault-Token: %s\n' "$(<"''${CREDENTIALS_DIRECTORY}/snapshot-token")" >"''${work}/header"

      # The token is periodic (768h); renewing it each night keeps it alive.
      curl -fsS -m 30 -o /dev/null -X POST -H @"''${work}/header" http://${apiAddress}/v1/auth/token/renew-self
      curl -fsS -m 300 -o "''${work}/openbao.snap" -H @"''${work}/header" \
        http://${apiAddress}/v1/sys/storage/raft/snapshot
      # A snapshot is a gzipped tar.
      gzip -t "''${work}/openbao.snap"

      age --encrypt --recipient "''${AGE_RECIPIENT}" -o "''${work}/''${object}" "''${work}/openbao.snap"
      rclone copyto "''${work}/''${object}" "r2:${bucket}/''${object}"

      size="$(stat -c %s "''${work}/openbao.snap")"
      {
        echo '# HELP openbao_snapshot_last_success_timestamp_seconds Time of the last OpenBao snapshot uploaded to R2.'
        echo '# TYPE openbao_snapshot_last_success_timestamp_seconds gauge'
        echo "openbao_snapshot_last_success_timestamp_seconds $(date +%s)"
        echo '# HELP openbao_snapshot_last_size_bytes Size of the last OpenBao snapshot before encryption.'
        echo '# TYPE openbao_snapshot_last_size_bytes gauge'
        echo "openbao_snapshot_last_size_bytes ''${size}"
      } >${metricsDir}/openbao_snapshot.prom.tmp
      mv ${metricsDir}/openbao_snapshot.prom.tmp ${metricsDir}/openbao_snapshot.prom
      echo "uploaded ''${object} (''${size} bytes)"
    '';
  };
in
{
  # The main OpenBao, bao.greyrock.io (trait `openbaoServer`): one Raft node on the data it had in Docker on TrueNAS
  # (home-ops docker/nas/07-openbao; how it is operated is in home-ops docker/nas/README.md, "OpenBao"). It unseals with
  # the transit key nas-unseal on dns-01 (nixos/modules/dns/openbao-unseal.nix). Every night a snapshot goes to R2.
  options.mySystem.traits.openbaoServer = lib.mkEnableOption "the main OpenBao, with its nightly snapshot to R2";

  config = lib.mkIf config.mySystem.traits.openbaoServer {
    assertions = [
      {
        assertion = config.mySystem.traits.nodeExporter && config.mySystem.internalCaddy.enable;
        message = "mySystem.traits.openbaoServer needs mySystem.traits.nodeExporter (its backup metrics) and mySystem.internalCaddy (TLS).";
      }
    ];

    # Its files are on a ZFS dataset, so the ids are fixed.
    users.users.openbao = {
      isSystemUser = true;
      uid = 2003;
      group = "openbao";
    };
    users.groups.openbao.gid = 2003;

    services.openbao = {
      enable = true;
      settings = {
        api_addr = "https://bao.greyrock.io";
        cluster_addr = "https://127.0.0.1:8201";
        ui = true;

        storage.raft = {
          node_id = "nas";
          path = "${stateDir}/data";
        };

        # By address, so unsealing needs no DNS. The seal renews its token at every start and while it runs.
        seal.transit = {
          address = "https://${unlocker}";
          token = "file://${credentials}/seal-token";
          key_name = "nas-unseal";
          mount_path = "transit/";
          tls_ca_cert = "${credentials}/unseal-ca.crt";
        };

        listener = {
          # Without TLS, for this host only (the port is not open in the firewall): Caddy, the OpenBao agent and the backup.
          # On the service address, not on localhost, because the AppRole `nas` is bound to it: a connection from this host to
          # one of its own addresses comes from that address. Caddy replaces any X-Forwarded-For a client sends, so OpenBao
          # sees each client's real address, which the other hosts' AppRoles are bound to.
          api = {
            type = "tcp";
            address = apiAddress;
            tls_disable = true;
            x_forwarded_for_authorized_addrs = "${addresses.nasServices}/32";
            x_forwarded_for_reject_not_present = false;
            telemetry.disallow_metrics = true;
          };
          # Metrics only, for the cluster Prometheus (home-ops scrapeconfigs/openbao.yaml).
          metrics = {
            type = "tcp";
            address = "${addresses.nas}:${toString metricsPort}";
            tls_disable = true;
            telemetry = {
              metrics_only = true;
              unauthenticated_metrics_access = true;
            };
          };
        };

        telemetry = {
          disable_hostname = true;
          prometheus_retention_time = "24h";
        };

        # Every request and response. The path is the container's: it is also in the Raft data, and OpenBao opens the file
        # there before it reads this, so with any other path it does not start on that data (tested in nixos/tests/nas.nix).
        # The unit has the dataset's directory there (BindPaths).
        audit.file.file = {
          description = "Every request and response, on the tank/apps dataset.";
          options.file_path = "/openbao/audit/audit.log";
        };
      };
    };

    systemd.services.openbao = {
      # It binds the host's addresses.
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      # It exits while the unlocker does not answer; keep trying, as Docker did.
      startLimitIntervalSec = 0;
      unitConfig.RequiresMountsFor = [ stateDir ];
      serviceConfig = {
        RestartSec = 5;
        ReadWritePaths = [ "${stateDir}/data" ];
        BindPaths = [ "${stateDir}/audit:/openbao/audit" ];
        LoadCredential = map (f: "${f}:${sealDir}/${f}") [
          "seal-token"
          "unseal-ca.crt"
        ];
      };
    };

    # Nightly, 90 days, with the names the container's start.sh gave the files, so the old ones age out too. OpenBao opens the
    # file again on SIGHUP.
    services.logrotate.enable = true;
    services.logrotate.settings."${stateDir}/audit/audit.log" = {
      su = "openbao openbao";
      frequency = "daily";
      rotate = 90;
      dateext = true;
      dateyesterday = true;
      dateformat = "-%Y-%m-%d";
      extension = ".log";
      missingok = true;
      notifempty = true;
      nocreate = true;
      compress = true;
      delaycompress = false;
      postrotate = "${config.systemd.package}/bin/systemctl kill --signal=HUP --kill-whom=main openbao.service; ${pkgs.coreutils}/bin/sleep 5";
    };

    mySystem.internalCaddy.sites.bao.upstream = apiAddress;
    # The agent's secrets include Caddy's own, so through Caddy it would wait for itself at every boot.
    # After a power cut OpenBao is sealed until dns-01 is back, and nothing here works without it: wait however long it takes.
    mySystem.openbaoAgent = {
      address = "http://${apiAddress}";
      waitForServer = true;
    };

    mySystem.monitoring.ports = [ metricsPort ];

    # 08:45 UTC, after dns-01's Technitium backup. Run one now: `systemctl start openbao-backup`.
    systemd.services.openbao-backup = {
      description = "OpenBao snapshot to R2";
      wants = [ "network-online.target" ];
      after = [
        "network-online.target"
        "openbao.service"
      ];
      unitConfig.RequiresMountsFor = [ stateDir ];
      # rclone reads its R2 remote from these and the secret's RCLONE_CONFIG_R2_* variables.
      environment = {
        RCLONE_CONFIG_R2_TYPE = "s3";
        RCLONE_CONFIG_R2_PROVIDER = "Cloudflare";
        RCLONE_CONFIG_R2_NO_CHECK_BUCKET = "true";
        # R2 answers rclone's HEAD ?versionId= upload check with 501.
        RCLONE_CONFIG_R2_NO_HEAD = "true";
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe backup;
        EnvironmentFile = secrets.openbao-backup-env.path;
        # The snapshot token (home-ops scripts/openbao/nas-init.sh wrote it) never leaves this host.
        LoadCredential = [
          "snapshot-token:${stateDir}/backup/snapshot-token"
          "unseal-ca.crt:${sealDir}/unseal-ca.crt"
        ];
        User = "openbao-backup";
        Group = "openbao-backup";
        ReadWritePaths = [ metricsDir ];
        PrivateTmp = true;
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };
    systemd.timers.openbao-backup = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*-*-* 08:45:00 UTC";
        Persistent = true;
      };
    };
    users.users.openbao-backup = {
      isSystemUser = true;
      group = "openbao-backup";
    };
    users.groups.openbao-backup = { };
    systemd.tmpfiles.rules = [
      "d ${sealDir} 0700 root root -"
      "d ${metricsDir} 0755 openbao-backup openbao-backup -"
    ];
    services.prometheus.exporters.node.extraFlags = [ "--collector.textfile.directory=${metricsDir}" ];

    # The age recipient (the private key is only in the owner's 1Password) and the R2 token limited to the bucket.
    mySystem.openbaoAgent.secrets.openbao-backup-env = {
      template = ''
        AGE_RECIPIENT={{ with secret "kv/data/hosts/nas/openbao-backups-age" }}{{ .Data.data.public_key }}{{ end }}
        {{ with secret "kv/data/hosts/nas/cloudflare-r2-openbao-backups" }}RCLONE_CONFIG_R2_ACCESS_KEY_ID={{ .Data.data.access_key_id }}
        RCLONE_CONFIG_R2_SECRET_ACCESS_KEY={{ .Data.data.secret_access_key }}
        RCLONE_CONFIG_R2_ENDPOINT={{ .Data.data.endpoint }}{{ end }}
      '';
      units = [ "openbao-backup.service" ];
    };
  };
}
