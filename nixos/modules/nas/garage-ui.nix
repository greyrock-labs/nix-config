{
  config,
  lib,
  pkgs,
  ...
}:
let
  package = pkgs.callPackage ../../../pkgs/garage-ui/package.nix { };
  secrets = config.mySystem.openbaoAgent.secrets;
  port = 8080;
  # No secret in here: it is in the Nix store.
  settings = (pkgs.formats.yaml { }).generate "garage-ui.yaml" {
    server = {
      host = "127.0.0.1";
      inherit port;
      environment = "production";
      root_url = "https://garage.greyrock.io";
    };
    garage = {
      endpoint = "127.0.0.1:3900";
      use_ssl = false;
      region = "us-east-1";
      admin_endpoint = "http://127.0.0.1:3903";
    };
    auth = {
      # Made at the first start, so sessions survive a restart.
      jwt_private_key_path = "/var/lib/garage-ui/jwt-key.pem";
      admin.enabled = false;
      token.enabled = false;
      oidc = {
        enabled = true;
        provider_name = "Pocket ID";
        issuer_url = "https://auth.greyrock.io";
        scopes = [
          "openid"
          "email"
          "profile"
          "groups"
        ];
        email_attribute = "email";
        username_attribute = "preferred_username";
        name_attribute = "name";
        role_attribute_path = "groups";
        admin_role = "garage-admins";
        cookie_secure = true;
      };
    };
    cors.enabled = false;
    # Never debug: it logs the OIDC access token.
    logging.level = "info";
  };
in
{
  # garage-ui, Garage's web interface, at garage.greyrock.io (trait `garageUi`): login through Pocket ID for the group
  # garage-admins. docs/servers/nas.md, "garage-ui", has where the settings come from and what its token may do.
  options.mySystem.traits.garageUi = lib.mkEnableOption "garage-ui, Garage's web interface";

  config = lib.mkIf config.mySystem.traits.garageUi {
    assertions = [
      {
        assertion = config.mySystem.traits.garage;
        message = "mySystem.traits.garageUi needs mySystem.traits.garage on the same host.";
      }
    ];

    # It exits when Garage's admin API or Pocket ID does not answer at its start. Pocket ID runs in the cluster, which needs
    # this host, so it retries for as long as it takes.
    systemd.services.garage-ui = {
      description = "Garage UI";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [
        "network-online.target"
        "garage.service"
      ];
      startLimitIntervalSec = 0;
      serviceConfig = {
        ExecStart = "${lib.getExe package} -config ${settings}";
        EnvironmentFile = secrets.garage-ui-env.path;
        DynamicUser = true;
        StateDirectory = "garage-ui";
        StateDirectoryMode = "0700";
        WorkingDirectory = "/var/lib/garage-ui";
        Restart = "always";
        RestartSec = 15;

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

    mySystem.internalCaddy.sites.garage.upstream = "127.0.0.1:${toString port}";

    # Its own admin token and its own read-only S3 key in Garage, and its OIDC client in Pocket ID.
    mySystem.openbaoAgent.secrets.garage-ui-env = {
      template = ''
        GARAGE_UI_GARAGE_ADMIN_TOKEN={{ with secret "kv/data/hosts/nas/garage-ui-admin-token" }}{{ .Data.data.token }}{{ end }}
        {{ with secret "kv/data/hosts/nas/garage-s3-garage-ui" }}GARAGE_UI_GARAGE_S3_ACCESS_KEY={{ .Data.data.access_key_id }}
        GARAGE_UI_GARAGE_S3_SECRET_KEY={{ .Data.data.secret_access_key }}{{ end }}
        {{ with secret "kv/data/cluster-push/pocket-id-garage-ui" }}GARAGE_UI_AUTH_OIDC_CLIENT_ID={{ .Data.data.client_id }}
        GARAGE_UI_AUTH_OIDC_CLIENT_SECRET={{ .Data.data.client_secret }}{{ end }}
      '';
      units = [ "garage-ui.service" ];
    };
  };
}
