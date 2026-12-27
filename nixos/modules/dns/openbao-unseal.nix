{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.dns;
  host = config.networking.hostName;
  # The static key, the TLS key and the TLS certificate, never from OpenBao: the NAS OpenBao unseals through this server,
  # so it cannot depend on it. Their originals are in the owner's 1Password (vault OpenBao, documents `Unlocker <host> -
  # static key`, `- TLS key`, `- TLS certificate`). The two keys are here only as <name>.cred, encrypted to this host's TPM
  # with systemd-creds, so the disk alone opens nothing; systemd decrypts them for the service at its start. Making the
  # files: docs/servers/README.md, "OpenBao unlocker keys".
  filesDir = "/var/lib/openbao-unseal";
  credentials = "/run/credentials/openbao.service";
  # A new static key gets the next number, here and in its file's name (OpenBao requires a new id for a new key).
  staticKey = "2";
  previousStaticKey = "1";
  # The NAS's VLAN 20 address: the only client of the API (its seal "transit" connects by address).
  nasAddress = (import ../../addresses.nix).nas;
  apiPort = 8200;
  metricsPort = 9201;
in
{
  # The OpenBao unlocker (dns-01 only): a one-node OpenBao that holds only the transit key nas-unseal, with which the
  # NAS OpenBao unseals itself; it unseals itself with the static seal from a key file encrypted to this host's TPM, so after a power cut
  # it comes up on its own and the NAS unseals through it. home-ops docker/dns-01/09-openbao-unseal (config.hcl),
  # README "OpenBao unlocker"; its tag `openbao-unseal` in ansible/dns/playbook.yaml placed the files. The Raft data
  # (/var/lib/private/openbao: the transit key, the policy and the NAS's token) is carried over from the Fedora host's
  # `openbao-unseal_data` volume; making or re-issuing the key and certificate is in home-ops scripts/openbao/README.md.
  options.mySystem.traits.openbaoUnseal = lib.mkEnableOption "the OpenBao unlocker holding the NAS OpenBao's transit key";

  config = lib.mkIf config.mySystem.traits.openbaoUnseal {
    assertions = [
      {
        assertion = config.mySystem.traits.dns;
        message = "mySystem.traits.openbaoUnseal needs mySystem.traits.dns (it listens on mySystem.dns.address).";
      }
    ];

    # This host and the NAS must never restart at the same time: the NAS's OpenBao unseals through this one. So it reboots
    # itself only while the NAS's OpenBao is up and unsealed (its health endpoint answers 200 for nothing else).
    mySystem.autoReboot.checks.nas-openbao = lib.getExe (
      pkgs.writeShellApplication {
        name = "reboot-check-nas-openbao";
        runtimeInputs = [ pkgs.curl ];
        text = "curl -sf -o /dev/null --max-time 10 https://bao.greyrock.io/v1/sys/health";
      }
    );

    services.openbao = {
      enable = true;
      settings = {
        api_addr = "https://${cfg.address}:${toString apiPort}";
        cluster_addr = "https://${cfg.address}:8201";
        ui = false;

        # One Raft node; its cluster ports (8201, 9202) stay closed.
        storage.raft = {
          node_id = host;
          path = "/var/lib/openbao";
        };

        seal.static = {
          current_key_id = "${host}-${staticKey}";
          current_key = "file://${credentials}/static-${staticKey}.key";
          previous_key_id = "${host}-${previousStaticKey}";
          previous_key = "file://${credentials}/static-${previousStaticKey}.key";
        };

        listener = {
          # The API, for the NAS only (firewall below), with the certificate of the private CA the NAS pins (SANs
          # <host>.internal.greyrock.io and the address).
          api = {
            type = "tcp";
            address = "${cfg.address}:${toString apiPort}";
            tls_cert_file = "${credentials}/tls.crt";
            tls_key_file = "${credentials}/tls.key";
            telemetry.disallow_metrics = true;
          };
          # Metrics only, for the cluster Prometheus (home-ops scrapeconfigs/openbao.yaml, target <address>:9201);
          # every other request is refused.
          metrics = {
            type = "tcp";
            address = "${cfg.address}:${toString metricsPort}";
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
      };
    };

    systemd.services.openbao = {
      # It binds the host's first address.
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      serviceConfig.LoadCredential = [ "tls.crt:${filesDir}/tls.crt" ];
      serviceConfig.LoadCredentialEncrypted = map (f: "${f}:${filesDir}/${f}.cred") [
        "static-${staticKey}.key"
        "static-${previousStaticKey}.key"
        "tls.key"
      ];
    };
    systemd.tmpfiles.rules = [ "d ${filesDir} 0700 root root -" ];

    networking.firewall.extraCommands = ''
      iptables -A nixos-fw -p tcp -s ${nasAddress} --dport ${toString apiPort} -j nixos-fw-accept
    '';
    mySystem.monitoring.ports = [ metricsPort ];
  };
}
