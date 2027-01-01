{
  config,
  lib,
  ...
}:
let
  cfg = config.mySystem.secrets;
  inherit (config.mySystem) traits;
  host = config.networking.hostName;

  # consul-template; `index` only for a key that is no identifier, because a missing key fails only in the other form.
  fromOpenbao =
    v:
    let
      field =
        if builtins.match "[A-Za-z_][A-Za-z0-9_]*" v.key != null then
          ".Data.data.${v.key}"
        else
          ''index .Data.data "${v.key}"'';
    in
    ''{{ with secret "kv/data/${v.path}" }}{{ ${field} }}{{ end }}'';

  # A value's name in sops-nix, which is also the name of a file below /run/secrets. The hash keeps `a` and `b-c` apart from
  # `a-b` and `c`: of two values with one name, sops-nix would take the first for both.
  sopsName =
    v:
    "${lib.replaceStrings [ "/" " " ] [ "-" "-" ] "${v.file}-${v.key}"}-${
      builtins.substring 0 8 (builtins.hashString "sha256" "${v.file}\n${v.key}")
    }";

  # The paths in OpenBao that would be one value in sops: two credentials must not become one.
  merged = lib.filterAttrs (_: paths: lib.length (lib.unique paths) > 1) (
    lib.groupBy' (paths: v: paths ++ [ v.path ]) [ ] sopsName (
      lib.concatMap (s: lib.attrValues s.values) (lib.attrValues cfg)
    )
  );

  # A deployment also starts a unit of sops-nix's list that was not running, so a backup would run during it. A oneshot reads
  # the file each time it starts anyway.
  restarts =
    unit:
    let
      service = config.systemd.services.${lib.removeSuffix ".service" unit} or null;
    in
    service == null || (service.serviceConfig.Type or "") != "oneshot";

  valueModule =
    { config, ... }:
    {
      options = {
        path = lib.mkOption {
          type = lib.types.str;
          example = "hosts/dns-01/desec-caddy";
          description = "Path in OpenBao, below `kv/`.";
        };
        key = lib.mkOption {
          type = lib.types.str;
          example = "token";
          description = "Key at that path, and in the sops file.";
        };
        file = lib.mkOption {
          type = lib.types.str;
          default =
            let
              parts = lib.splitString "/" config.path;
            in
            if lib.head parts == "hosts" then
              lib.concatStringsSep "/" (lib.tail parts)
            else
              "${host}/${lib.last parts}";
          defaultText = lib.literalMD "`<host>/<name>` for `hosts/<host>/<name>`, else this host and the path's last part";
          description = "The sops file, below `secrets/` and without `.yaml`.";
        };
      };
    };

  secretModule =
    { name, config, ... }:
    {
      options = {
        values = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule valueModule);
          description = "The values the file is made from, by the name `content` has for them.";
        };
        content = lib.mkOption {
          type = lib.types.functionTo lib.types.str;
          example = lib.literalExpression ''v: "DESEC_TOKEN=''${v.token}"'';
          description = "The file's contents, a function of the values.";
        };
        onDisk = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = ''
            A fixed place for the file. The OpenBao agent keeps it there over a boot, so its units start with the last value
            while OpenBao is away; sops makes it a link.
          '';
        };
        path = lib.mkOption {
          type = lib.types.str;
          readOnly = true;
          default =
            if config.onDisk != null then
              config.onDisk
            else if traits.sops then
              "/run/secrets/rendered/${name}"
            else
              "/run/secrets/${name}";
          defaultText = lib.literalMD "depends on where the host's secrets come from";
          description = "Where the file is.";
        };
        owner = lib.mkOption {
          type = lib.types.str;
          default = "root";
          description = "Owner of the file.";
        };
        group = lib.mkOption {
          type = lib.types.str;
          default = "root";
          description = "Group of the file.";
        };
        mode = lib.mkOption {
          type = lib.types.str;
          default = "0400";
          description = "Mode of the file.";
        };
        units = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "caddy.service" ];
          description = "Units that read the file: they start after it exists, and one that is running restarts when it changes.";
        };
      };
    };
in
{
  # Files with secrets, for a host that reads them from OpenBao (trait `openbaoAgent`) or from sops files in this repository
  # (trait `sops`). A module says once what it needs, so hosts move from the one to the other one at a time
  # (docs/servers/secrets-plan.md).
  options.mySystem = {
    secrets = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule secretModule);
      default = { };
      description = "Files with secrets, by name.";
    };
    sops.directory = lib.mkOption {
      type = lib.types.either lib.types.path lib.types.str;
      default = ../../secrets;
      description = "Directory of the sops files; the VM test has its own.";
    };
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = !(traits.openbaoAgent && traits.sops);
          message = "Set only one of mySystem.traits.openbaoAgent and mySystem.traits.sops.";
        }
        {
          assertion = cfg != { } -> traits.openbaoAgent || traits.sops;
          message = "${host} has secrets (${lib.concatStringsSep ", " (lib.attrNames cfg)}): set mySystem.traits.openbaoAgent or mySystem.traits.sops.";
        }
        {
          assertion = traits.sops -> merged == { };
          message = "These paths are one value in sops, so set `file` for one of them: ${
            lib.concatMapStringsSep "; " (lib.concatStringsSep ", ") (lib.attrValues merged)
          }.";
        }
        {
          # sops-nix writes no file at all on a host without a value.
          assertion = lib.all (s: s.values != { }) (lib.attrValues cfg);
          message = "Every mySystem.secrets needs at least one of `values`.";
        }
      ];

      # Only age keys that are safe against quantum computers. sops-nix would add the SSH host keys by itself, which are not.
      sops = {
        age = {
          keyFile = "/var/lib/sops-nix/key.txt";
          sshKeyPaths = [ ];
        };
        gnupg.sshKeyPaths = [ ];
      };
    }

    (lib.mkIf traits.openbaoAgent {
      mySystem.openbaoAgent.secrets = lib.mapAttrs (_: s: {
        template = s.content (lib.mapAttrs (_: fromOpenbao) s.values);
        inherit (s)
          path
          owner
          group
          mode
          units
          ;
      }) cfg;
    })

    # Decrypted by the activation script, before any unit starts and without the network.
    (lib.mkIf traits.sops {
      sops.secrets = lib.listToAttrs (
        lib.concatMap (
          s:
          map (
            v:
            lib.nameValuePair (sopsName v) {
              # A path of its own, so a host is rebuilt only for its own files.
              sopsFile = config.mySystem.sops.directory + "/${v.file}.yaml";
              inherit (v) key;
            }
          ) (lib.attrValues s.values)
        ) (lib.attrValues cfg)
      );
      sops.templates = lib.mapAttrs (_: s: {
        content = s.content (lib.mapAttrs (_: v: config.sops.placeholder.${sopsName v}) s.values);
        inherit (s)
          path
          owner
          group
          mode
          ;
        restartUnits = lib.filter restarts s.units;
      }) cfg;
      # Even a dry run of sops-nix removes the agent's /run/secrets, on a host that still uses it.
      system.activationScripts = lib.mkIf (cfg != { }) {
        setupSecrets.supportsDryActivation = lib.mkForce false;
      };
    })
  ];
}
