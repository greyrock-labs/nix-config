{
  config,
  lib,
  pkgs,
  ...
}:
let
  package = pkgs.callPackage ../../../pkgs/zot/package.nix { };
  secrets = config.mySystem.openbaoAgent.secrets;
  dataDir = "/mnt/tank/apps/zot/data";
  # ./zot.json is home-ops docker/nas/06-zot/config/config.json, unchanged; these are the values that differ here.
  settings = (pkgs.formats.json { }).generate "zot.json" (
    lib.recursiveUpdate (lib.importJSON ./zot.json) {
      storage.rootDirectory = dataDir;
      http = {
        address = "127.0.0.1";
        auth = {
          htpasswd.path = secrets.zot-htpasswd.path;
          sessionKeysFile = secrets.zot-session-keys.path;
          openid.providers.oidc.credentialsFile = secrets.zot-oidc.path;
        };
      };
    }
  );
  secret = template: {
    inherit template;
    owner = "zot";
    group = "zot";
    units = [ "zot.service" ];
  };
  json = name: template: secret template // { path = "/run/secrets/${name}.json"; };
in
{
  # zot, the container registry registry.greyrock.io (trait `zot`): the mirrors the cluster nodes pull through
  # (docs/servers/nas.md, "zot").
  options.mySystem.traits.zot = lib.mkEnableOption "zot, the container registry";

  config = lib.mkIf config.mySystem.traits.zot {
    users.users.zot = {
      isSystemUser = true;
      uid = 2002;
      group = "zot";
    };
    users.groups.zot.gid = 2002;

    systemd.services.zot = {
      description = "zot container registry";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      unitConfig.RequiresMountsFor = [ dataDir ];
      serviceConfig = {
        ExecStart = "${lib.getExe package} serve ${settings}";
        User = "zot";
        Group = "zot";
        ReadWritePaths = [ dataDir ];
        Restart = "always";
        RestartSec = 5;
        LimitNOFILE = 65536;

        CapabilityBoundingSet = "";
        NoNewPrivileges = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        LockPersonality = true;
      };
    };

    mySystem.internalCaddy.sites.registry.upstream = "127.0.0.1:5000";

    mySystem.openbaoAgent.secrets = {
      zot-htpasswd = secret ''{{ with secret "kv/data/hosts/nas/zot" }}{{ .Data.data.htpasswd }}{{ end }}'';
      # zot reads these two by their extension.
      zot-session-keys = json "zot-session-keys" ''{{ with secret "kv/data/hosts/nas/zot" }}{{ .Data.data.session_keys }}{{ end }}'';
      zot-oidc = json "zot-oidc" ''{{ with secret "kv/data/cluster-push/pocket-id-zot" }}{"clientid": "{{ .Data.data.client_id }}", "clientsecret": "{{ .Data.data.client_secret }}"}{{ end }}'';
    };
  };
}
