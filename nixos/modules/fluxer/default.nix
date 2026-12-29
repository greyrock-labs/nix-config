{
  config,
  lib,
  pkgs,
  ...
}:
let
  addresses = import ../../addresses.nix;
  cfg = config.mySystem.fluxer;
  secrets = config.mySystem.openbaoAgent.secrets;
  dataDir = "/var/lib/fluxer";
  backupDir = "${dataDir}/backups";
  # The image runs as this user (docker inspect fluxer: User 65532:65532); fluxer-data is owned by it.
  fluxerUid = "65532";
  # Fluxer's HTTP port in proxy mode, behind Caddy.
  fluxerPort = 8080;
  logDir = config.services.caddy.logDir;

  # Caddy logs full URLs, and some of Fluxer's hold a secret: `?token=` in its e-mail links (password reset, verification, IP
  # authorization, undoing a change of address; fluxerapp/fluxer#4972) and downloads, and the path of the reset check, of a
  # login handoff and of a webhook. The logs get REDACTED in its place. A regexp and not the filter `query`, which writes
  # the whole query anew: CrowdSec has to see the rest as it was sent.
  redactSecrets = "regexp ([?&]token=)[^&#]*|(/auth/(?:reset|handoff)/|/webhooks/[0-9]+/)[^/?#]+ \${1}\${2}REDACTED";
  logFormat = ''
    format filter {
      wrap json
      request>uri ${redactSecrets}
      request>headers>Referer ${redactSecrets}
      resp_headers>Location ${redactSecrets}
    }
  '';

  # docker/fluxer/02-caddy/site/: the legal pages Fluxer's instance settings link to.
  site = ./site;

  # ansible/fluxer/templates/fluxer-backup-sweep.sh.j2 with the paths of this host: each finished archive Fluxer writes
  # into its backups folder (scheduled, pre-upgrade or manual) is encrypted with age, uploaded to R2 and deleted, and the
  # cadshosting Gatus heartbeat `fluxer backup` is told. Fluxer writes <name>.tar.zst.partial and renames it when it is
  # complete; a restore stages its archive under a dot name. The glob skips both. rclone checks a multipart upload with
  # HEAD ?versionId=, which R2 answers with 501 although the object is stored; the raised cutoff sends one PUT instead.
  sweep = pkgs.writeShellApplication {
    name = "fluxer-backup-sweep";
    runtimeInputs = [
      pkgs.age
      pkgs.coreutils
      pkgs.curl
      pkgs.rclone
    ];
    text = ''
      shopt -s nullglob

      dir=${backupDir}

      heartbeat() {
        curl -fsS -m 20 -X POST \
          -H "Authorization: Bearer $(cat ${secrets.fluxer-backup-heartbeat.path})" \
          "https://status.cadshosting.com/api/v1/endpoints/external_fluxer-backup/external?success=$1" >/dev/null
      }
      trap 'heartbeat false || true' ERR

      # Loop until empty: an archive finished while this runs gets no new trigger.
      while files=("$dir"/[!.]*.tar.zst) && [[ -n "''${files[0]:-}" ]]; do
        for f in "''${files[@]}"; do
          object="$(basename "$f").age"
          age --encrypt --recipient ${lib.escapeShellArg cfg.backup.ageRecipient} "$f" \
            | rclone --config ${secrets.fluxer-backup-rclone.path} rcat --streaming-upload-cutoff 1G \
              "r2:${cfg.backup.bucket}/$object"
          rm -f -- "$f"
          echo "uploaded $object"
          heartbeat true
        done
      done
    '';
  };
in
{
  # Fluxer for fluxer.cadshosting.com (fluxer): Fluxer's all-in-one image (PostgreSQL, the API, LiveKit and the rest
  # inside) behind Caddy, and the sweep that moves Fluxer's own backups to R2 encrypted. Written from home-ops
  # docker/fluxer/ (02-caddy, 03-fluxer) and ansible/fluxer/ (the backup sweep, the firewall, the UDP buffer). nixpkgs
  # has no Fluxer server (its fluxer-bin is the desktop client), so it runs in virtualisation.oci-containers. CrowdSec is
  # nixos/modules/crowdsec.nix (with Caddy's access log added here), the country blocks nixos/modules/geo-block.nix, the
  # tunnel nixos/modules/wg-home.nix.
  options.mySystem.traits.fluxer = lib.mkEnableOption "Fluxer for fluxer.cadshosting.com behind Caddy";

  options.mySystem.fluxer = {
    domain = lib.mkOption {
      type = lib.types.str;
      default = "fluxer.cadshosting.com";
      description = "Fluxer's public name (FLUXER_DOMAIN), which Caddy serves.";
    };
    publicAddress = lib.mkOption {
      type = lib.types.str;
      example = "192.3.55.67";
      description = "The host's public IPv4 address, which LiveKit announces for voice and video (FLUXER_LIVEKIT_NODE_IP).";
    };
    backup = {
      bucket = lib.mkOption {
        type = lib.types.str;
        default = "bonk-squad-fluxer";
        description = "The R2 bucket the encrypted backups go to (R2 deletes objects after 30 days).";
      };
      ageRecipient = lib.mkOption {
        type = lib.types.str;
        # ansible/fluxer/playbook.yaml `fluxer_backup_age_recipient`; the private key is OpenBao
        # kv/workstation/fluxer-backups-age and never on the host.
        default = "age14nzfz6wnmk58et9e5zspdp87x2uzw24s7nr3248s982as6jt83aqlcx05f";
        description = "The age public key each backup is encrypted to.";
      };
    };
  };

  config = lib.mkIf config.mySystem.traits.fluxer {
    assertions = [
      {
        assertion =
          config.mySystem.traits.wgHome
          && config.mySystem.traits.openbaoAgent
          && config.mySystem.traits.crowdsec;
        message = "mySystem.traits.fluxer needs mySystem.traits.wgHome, mySystem.traits.openbaoAgent and mySystem.traits.crowdsec.";
      }
    ];

    # Through the tunnel: kerfuffle, whose Prometheus scrapes the exporters (beside office-gw, the NAS OpenBao and
    # envoy-internal, which wg-home.nix adds). Nothing public goes home: Fluxer answers on this host.
    mySystem.wgHome.allowedIPs = [ "${addresses.kerfuffle}/32" ];
    mySystem.monitoring = {
      scrapers = [ addresses.kerfuffle ];
      interface = "wg-home";
    };

    # As on Fedora (firewalld zone public: ssh, 80, 443, 443/udp, 7881, 7882/udp). Fluxer's own HTTP port, 8080, stays
    # closed: only Caddy reaches it, over loopback. On the tunnel only the exporters are open, to kerfuffle, as the
    # Fedora zone wg-home allowed only node-exporter.
    networking.firewall = {
      allowedTCPPorts = [
        80
        443
        7881
      ];
      allowedUDPPorts = [
        443
        7882
      ];
    };

    # LiveKit asks for a larger UDP receive buffer and logs a warning without it (ansible/fluxer, sysctl 90-fluxer.conf).
    boot.kernel.sysctl."net.core.rmem_max" = 5000000;

    # docker/fluxer/03-fluxer/docker-compose.yaml. On Fedora Fluxer sat on its own bridge with Caddy, publishing
    # 7881/tcp and 7882/udp, and trusted forwarded addresses from that bridge's subnet. Here it shares the host's
    # network: in the container only fluxerd's 8080 and LiveKit's 7881 and 7882 listen beyond loopback (`ss -tulnp` in
    # its namespace, 2026-12-22; everything else is on 127.0.0.1, ports 14222 to 18094), so no NAT is needed and the
    # INPUT chain's country blocks and CrowdSec bans cover voice too. Caddy reaches it on 127.0.0.1, the only proxy it
    # trusts. Its data (PostgreSQL, uploads, keys, backups) is fluxer-data, carried over to /var/lib/fluxer.
    virtualisation.oci-containers.containers.fluxer = {
      # renovate: datasource=docker depName=ghcr.io/fluxerapp/fluxer
      image = "ghcr.io/fluxerapp/fluxer:2026.1229.162338@sha256:78eb87fbfc9fdbf61e8054ea038c64f6b764ca24d5c09acef7c9214fd6feb648";
      environment = {
        FLUXER_INSTALL_METHOD = "compose";
        FLUXER_DOMAIN = cfg.domain;
        FLUXER_EDGE_MODE = "proxy";
        FLUXER_EDGE_TRUSTED_PROXIES = "127.0.0.1/32";
        # Voice and video bypass Caddy and connect straight to the host.
        FLUXER_LIVEKIT_NODE_IP = cfg.publicAddress;
        # Cloudflare Email Sending as noreply@cadshosting.com; the token is in fluxer-env.
        FLUXER_EMAIL_DELIVERY = "smtp";
        FLUXER_EMAIL_FROM_EMAIL = "noreply@cadshosting.com";
        FLUXER_EMAIL_SMTP_HOST = "smtp.mx.cloudflare.net";
        FLUXER_EMAIL_SMTP_PORT = "465";
        FLUXER_EMAIL_SMTP_TLS_MODE = "implicit";
        FLUXER_EMAIL_SMTP_USERNAME = "api_token";
        # Backups land unencrypted in backups/; fluxer-backup-sweep encrypts, uploads and deletes each. The hour is UTC.
        FLUXER_BACKUP_HOUR = "9";
        FLUXER_BACKUP_ON_UPGRADE = "true";
        FLUXER_BACKUP_SCHEDULE = "daily";
      };
      environmentFiles = [ secrets.fluxer-env.path ];
      volumes = [ "${dataDir}:/var/lib/fluxer" ];
      networks = [ "host" ];
      # PostgreSQL inside the container needs up to 130 s to stop cleanly (compose `stop_grace_period`).
      extraOptions = [ "--stop-timeout=130" ];
    };
    systemd.services.${config.virtualisation.oci-containers.containers.fluxer.serviceName}.serviceConfig.TimeoutStopSec =
      lib.mkForce 150;

    systemd.tmpfiles.rules = [ "d ${dataDir} 0700 ${fluxerUid} ${fluxerUid} -" ];

    # docker/fluxer/02-caddy/config/Caddyfile, but for the upstream (127.0.0.1) and the static pages (from the store).
    # fluxer-doco-cd.greyrock.io goes with doco-cd. A Google Trust Services certificate over the HTTP or TLS-ALPN
    # challenge; the ACME account bound to the EAB key and the certificate are carried over from the container's
    # caddy-data volume to /var/lib/caddy/.local/share/caddy (caddy's home). The access log is CrowdSec's (below), so it
    # is readable by the caddy group.
    services.caddy = {
      enable = true;
      environmentFile = secrets.caddy-env.path;
      acmeCA = "https://dv.acme-v02.api.pki.goog/directory";
      logFormat = ''
        output stdout
        ${logFormat}
      '';
      globalConfig = ''
        email {$CADDY_ACME_EMAIL}
        acme_eab {
          key_id {$GTS_EAB_KID}
          mac_key {$GTS_EAB_HMAC}
        }
      '';
      # Caddy replaces any client-sent X-Forwarded-For, passes WebSockets through and sets no body limit, which covers
      # Fluxer's reverse-proxy requirements.
      extraConfig = ''
        ${cfg.domain} {
          tls {
            protocols tls1.3
            curves x25519mlkem768 x25519 secp256r1
          }
          log {
            output file ${logDir}/access.log {
              mode 0640
              roll_size 10MiB
              roll_keep 5
            }
            ${logFormat}
          }

          @legal path /terms /privacy /guidelines
          handle @legal {
            root * ${site}
            rewrite * {path}.html
            file_server
          }
          handle_path /legal/* {
            root * ${site}
            file_server
          }

          handle {
            reverse_proxy 127.0.0.1:${toString fluxerPort}
          }
        }
      '';
    };

    # docker/fluxer/01-crowdsec: Caddy's access logs as well as sshd from the journal (acquis.d), with the caddy
    # collection.
    services.crowdsec = {
      hub.collections = [ "crowdsecurity/caddy" ];
      extraGroups = [ config.services.caddy.group ];
      readOnlyPaths = [ logDir ];
      settings.acquisitions = [
        {
          source = "journalctl";
          journalctl_filter = [ "_SYSTEMD_UNIT=sshd.service" ];
          labels.type = "syslog";
        }
        {
          filenames = [ "${logDir}/*.log" ];
          labels.type = "caddy";
        }
      ];
    };

    # ansible/fluxer/templates/fluxer-backup-sweep.{path,service,timer}: the path unit fires when an archive is renamed
    # into place, and an hourly timer retries anything it missed.
    systemd.services.fluxer-backup-sweep = {
      description = "Encrypt Fluxer backups and move them to R2";
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe sweep;
      };
    };
    systemd.paths.fluxer-backup-sweep = {
      description = "Watch Fluxer's backups folder";
      wantedBy = [ "multi-user.target" ];
      pathConfig.PathChanged = backupDir;
    };
    systemd.timers.fluxer-backup-sweep = {
      description = "Hourly retry for Fluxer backups the watcher missed";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5min";
        OnCalendar = "hourly";
      };
    };

    # What docker/fluxer/.doco-cd.yaml and the playbook's backup tag read. The host's policy host-fluxer allows
    # kv/hosts/fluxer/*; the shared paths are in its entry in home-ops scripts/openbao/nixos_hosts.yaml.
    mySystem.openbaoAgent.secrets = {
      # Read by systemd (EnvironmentFile), so root-only. The e-mail address of the ACME account (also public-edge's) and
      # the Google Trust Services EAB key it registered with; the account itself is carried over.
      caddy-env = {
        template = ''
          CADDY_ACME_EMAIL={{ with secret "kv/data/shared/public-edge-acme" }}{{ .Data.data.username }}{{ end }}
          {{ with secret "kv/data/hosts/${config.networking.hostName}/google-trust-services-eab" }}GTS_EAB_KID={{ .Data.data.kid }}
          GTS_EAB_HMAC={{ .Data.data.hmac }}{{ end }}
        '';
        units = [ "caddy.service" ];
      };
      # Read by podman (--env-file) as root. Fluxer's own token for Cloudflare Email Sending.
      fluxer-env = {
        template = ''
          FLUXER_EMAIL_SMTP_PASSWORD={{ with secret "kv/data/hosts/${config.networking.hostName}/cloudflare-email" }}{{ .Data.data.credential }}{{ end }}
        '';
        units = [ "${config.virtualisation.oci-containers.containers.fluxer.serviceName}.service" ];
      };
      # The R2 token (Object Read & Write on the bucket, limited to the host's address). Host policies may not read
      # kv/ansible/, where Ansible had it, so the token moves to kv/hosts/fluxer/ at the install (docs/servers/README.md,
      # "fluxer").
      fluxer-backup-rclone = {
        template = ''
          {{ with secret "kv/data/hosts/${config.networking.hostName}/cloudflare-r2-backups" }}[r2]
          type = s3
          provider = Cloudflare
          access_key_id = {{ .Data.data.access_key_id }}
          secret_access_key = {{ .Data.data.secret_access_key }}
          endpoint = {{ .Data.data.endpoint }}
          acl = private
          no_check_bucket = true
          no_head = true{{ end }}
        '';
        units = [ "fluxer-backup-sweep.service" ];
      };
      # The cadshosting Gatus heartbeat `fluxer backup`; its other end is the cluster's gatus-cadshosting.
      fluxer-backup-heartbeat = {
        template = ''{{ with secret "kv/data/cluster/gatus-fluxer-backup-heartbeat" }}{{ .Data.data.token }}{{ end }}'';
        units = [ "fluxer-backup-sweep.service" ];
      };
    };
  };
}
