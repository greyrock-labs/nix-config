{
  config,
  lib,
  pkgs,
  ...
}:
let
  secrets = config.mySystem.openbaoAgent.secrets;
  metadataDir = "/mnt/tank/garage/meta";
  dataDir = "/mnt/tank/garage/data";
in
{
  # Garage, the S3 service before RustFS (trait `garage`): only on localhost, for garage-ui and as the way back, until it is removed
  # (docs/servers/nas-rustfs-plan.md, task 11). docs/servers/nas.md, "Garage's setup" has the reasons for these settings. The layout
  # is in the metadata, so no --single-node.
  options.mySystem.traits.garage = lib.mkEnableOption "Garage, the S3 service";

  config = lib.mkIf config.mySystem.traits.garage {
    # The owner of both datasets.
    users.users.garage = {
      isSystemUser = true;
      uid = 3006;
      group = "garage";
    };
    users.groups.garage.gid = 3006;

    services.garage = {
      enable = true;
      package = pkgs.garage_2;
      environmentFile = secrets.garage-env.path;
      settings = {
        metadata_dir = metadataDir;
        data_dir = dataDir;
        db_engine = "sqlite";
        metadata_auto_snapshot_interval = "6h";
        # One node has no replica to repair from, so writes reach the disk before they are acknowledged.
        metadata_fsync = true;
        data_fsync = true;
        # Every block waits for the hard drives, so few large blocks are much faster than the default 1 MiB ones.
        block_size = "10MiB";
        replication_factor = 1;

        rpc_bind_addr = "127.0.0.1:3901";
        rpc_public_addr = "127.0.0.1:3901";

        # For garage-ui and the way back.
        s3_api = {
          api_bind_addr = "127.0.0.1:3900";
          s3_region = "us-east-1";
        };
        # For garage-ui. On localhost, because /metrics answers without a token here; no admin_token, which could do everything.
        admin.api_bind_addr = "127.0.0.1:3903";
      };
    };

    systemd.services.garage = {
      unitConfig.RequiresMountsFor = [
        metadataDir
        dataDir
      ];
      serviceConfig = {
        DynamicUser = false;
        User = "garage";
        Group = "garage";
        ProtectSystem = "strict";
        PrivateTmp = true;
        Restart = "on-failure";
        RestartSec = 5;
      };
    };

    mySystem.openbaoAgent.secrets.garage-env = {
      template = ''
        GARAGE_RPC_SECRET={{ with secret "kv/data/hosts/nas/garage" }}{{ .Data.data.rpc_secret }}{{ end }}
      '';
      units = [ "garage.service" ];
    };
  };
}
