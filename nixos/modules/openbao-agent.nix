{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.openbaoAgent;
  # nixpkgs' services.openbao-agent (the vault-agent module with the openbao package and `bao agent`) names the unit
  # openbao-agent-<instance>.
  unit = "openbao-agent-host.service";
  # The agent renders each template here first, root-only; its exec hook then installs the file at its destination
  # with its owner and mode. The OpenBao template stanza has no owner, so writing in place would leave a root-owned
  # file a service could read before it is fixed. The directory survives agent restarts, so a restart compares with
  # what was rendered before and runs no hook (no service restart) unless a value changed. After a boot it is empty and
  # every hook runs; it restarts nothing for a file that is on the disk with the same contents (a `path` outside /run).
  stagingDir = "/run/openbao-agent/staging";

  secretModule =
    { name, ... }:
    {
      options = {
        template = lib.mkOption {
          type = lib.types.lines;
          example = ''{{ with secret "kv/data/hosts/dns-01/technitium" }}{{ .Data.data.api_token }}{{ end }}'';
          description = "The file's contents, a consul-template template (OpenBao Agent templates; KV v2 reads `kv/data/<path>`).";
        };
        path = lib.mkOption {
          type = lib.types.str;
          default = "/run/secrets/${name}";
          description = ''
            Where the rendered file is installed. Below /run it is gone after a boot, and its units wait for OpenBao; on
            the disk they start with the last value.
          '';
        };
        owner = lib.mkOption {
          type = lib.types.str;
          default = "root";
          description = "Owner of the installed file.";
        };
        group = lib.mkOption {
          type = lib.types.str;
          default = "root";
          description = "Group of the installed file.";
        };
        mode = lib.mkOption {
          type = lib.types.str;
          default = "0400";
          description = "Mode of the installed file.";
        };
        units = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "technitium-dns-server.service" ];
          description = ''
            Units that read the file: they start only once it exists, and are restarted when it changes (a new value in
            OpenBao reaches them within the agent's render interval).
          '';
        };
      };
    };

  installer = pkgs.writeShellApplication {
    name = "openbao-install";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.diffutils
      config.systemd.package
    ];
    text = builtins.readFile ./openbao-install.sh;
  };
  install =
    name: s:
    pkgs.writeShellScript "openbao-secret-${name}" ''
      exec ${lib.getExe installer} ${
        lib.escapeShellArgs (
          [
            "${stagingDir}/${name}"
            s.path
            s.owner
            s.group
            s.mode
          ]
          ++ s.units
        )
      }
    '';
in
{
  options.mySystem.openbaoAgent = {
    address = lib.mkOption {
      type = lib.types.str;
      default = "https://bao.greyrock.io";
      description = "The OpenBao server the agent logs in to.";
    };
    waitForServer = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether the units that read secrets wait for them without a limit, with the agent trying again at least every 30
        seconds: for the host that runs the OpenBao server, which can come up long after the host does, and for the DHCP
        servers, which have to come up before it. Otherwise they give up after 5 minutes and stay down.
      '';
    };
    approleDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/openbao-agent/approle";
      description = ''
        Directory holding the host's AppRole `role_id` and `secret_id` files (root, mode 0400), placed at install and
        never in this repository (docs/servers/README.md, "Secrets").
      '';
    };
    secrets = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule secretModule);
      default = { };
      description = "Files rendered from OpenBao, by name.";
    };
  };

  config = lib.mkIf config.mySystem.traits.openbaoAgent {
    # One agent per host logs in to the NAS OpenBao with the host's own AppRole (named after the host, policy
    # host-<host>, as home-ops names the doco-cd hosts' AppRoles) and renders every file in mySystem.openbaoAgent.secrets.
    # It keeps no token on disk: templates use the auto-auth token in memory. `journalctl -u openbao-agent-host`
    # shows its logins and renders.
    services.openbao-agent.instances.host = {
      enable = true;
      settings = {
        vault.address = cfg.address;
        auto_auth.method = [
          (
            {
              type = "approle";
              config = {
                role_id_file_path = "${cfg.approleDir}/role_id";
                secret_id_file_path = "${cfg.approleDir}/secret_id";
                # The secret_id has no TTL and is read again after every restart; the agent's default deletes it.
                remove_secret_id_file_after_reading = false;
              };
            }
            // lib.optionalAttrs cfg.waitForServer { max_backoff = "30s"; }
          )
        ];
        template_config = {
          # Exit (and let systemd restart it) once the retries are spent, rather than keep a stale render forever.
          exit_on_retry_failure = true;
          # KV v2 values have no lease: read again this often, so a changed value arrives without a restart.
          static_secret_render_interval = "5m";
        };
        template = lib.mapAttrsToList (name: s: {
          contents = s.template;
          destination = "${stagingDir}/${name}";
          perms = "0400";
          backup = false;
          error_on_missing_key = true;
          exec.command = [ "${install name s}" ];
        }) cfg.secrets;
      };
    };

    systemd.services = {
      openbao-agent-host = {
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        # The module starts the agent with a 60 s start limit of 3; space the restarts so an OpenBao outage at boot
        # does not use them up at once.
        serviceConfig = {
          RestartSec = "30s";
          RuntimeDirectoryMode = "0700";
          RuntimeDirectoryPreserve = true;
        };
      };
    }
    # A unit that reads a secret waits for its file: the agent itself is a plain long-running service, so ordering
    # after it alone would start the reader before the first render.
    // lib.mapAttrs' (
      name: s:
      lib.nameValuePair "openbao-secret-${name}" {
        description = "Wait for ${s.path} from OpenBao";
        # wants, not requires: restarting the agent must not stop the units that read its files.
        wants = [ unit ];
        after = [ unit ];
        before = s.units;
        requiredBy = s.units;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          TimeoutStartSec = if cfg.waitForServer then "infinity" else "5min";
        };
        script = ''
          until [ -e ${lib.escapeShellArg s.path} ]; do sleep 1; done
        '';
      }
    ) cfg.secrets;

    systemd.tmpfiles.rules = [
      "d ${cfg.approleDir} 0700 root root -"
      "d /run/secrets 0751 root root -"
    ];
  };
}
