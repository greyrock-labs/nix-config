{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.rustfs;
  secrets = config.mySystem.secrets;
  consoleUrl = "https://rustfs.greyrock.io";
  issuer = "https://auth.greyrock.io";
  mountPoint = n: "/mnt/rustfs/${toString n}";
  mountUnits = lib.imap0 (n: _: "mnt-rustfs-${toString n}.mount") cfg.disks;
  trial = cfg.disks == [ ];
  trialDir = "rustfs-trial";
in
{
  # RustFS, the S3 service s3.greyrock.io (trait `rustfs`), with its Console at rustfs.greyrock.io: login through Pocket
  # ID for the group rustfs-admins. docs/servers/nas-rustfs.md has the reasons for these settings.
  options.mySystem.traits.rustfs = lib.mkEnableOption "RustFS, the S3 service, and its Console";

  options.mySystem.rustfs.disks = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    example = [
      "RUSTFS0"
      "RUSTFS1"
      "RUSTFS2"
      "RUSTFS3"
    ];
    description = ''
      The labels of RustFS's XFS filesystems, one whole disk each, mounted at /mnt/rustfs/0, /mnt/rustfs/1 and so on. The order
      and the number are part of RustFS's data: never change them on a filled set. Without any, RustFS keeps its data in
      /var/lib/${trialDir} on the system disk, for a trial. So it is none or four different ones.
    '';
  };

  config = lib.mkIf config.mySystem.traits.rustfs {
    assertions = [
      {
        assertion = trial || (lib.length cfg.disks == 4 && lib.allUnique cfg.disks);
        message = "mySystem.rustfs.disks needs four different labels, or none for a trial.";
      }
    ];

    # nofail: without a disk the machine still boots, and RustFS serves from the others.
    fileSystems = lib.listToAttrs (
      lib.imap0 (
        n: label:
        lib.nameValuePair (mountPoint n) {
          device = "/dev/disk/by-label/${label}";
          fsType = "xfs";
          options = [
            "noatime"
            "nofail"
          ];
        }
      ) cfg.disks
    );

    services.rustfs = {
      enable = true;
      package =
        inputs.nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system}.callPackage
          ../../../pkgs/rustfs/package.nix
          { };
      environmentFile = secrets.rustfs-env.path;
      settings = {
        RUSTFS_VOLUMES =
          if trial then
            "/var/lib/${trialDir}"
          else
            "/mnt/rustfs/{0...${toString (lib.length cfg.disks - 1)}}";
        # Behind Caddy.
        RUSTFS_ADDRESS = "127.0.0.1:9000";
        RUSTFS_CONSOLE_ADDRESS = "127.0.0.1:9001";
        RUSTFS_REGION = "us-east-1";
        # An acknowledged write is on disk.
        RUSTFS_DURABILITY_MODE = "strict";
        RUSTFS_CHECK_UPDATE = "false";
        # Caddy keeps an idle connection for 2 minutes. RustFS has to keep it longer (default 75 s), or an upload sent on a
        # connection it has just closed fails.
        RUSTFS_HTTP1_HEADER_READ_TIMEOUT = "180";

        RUSTFS_BROWSER_REDIRECT_URL = consoleUrl;
        RUSTFS_IDENTITY_OPENID_ENABLE = "on";
        RUSTFS_IDENTITY_OPENID_CONFIG_URL = issuer;
        RUSTFS_IDENTITY_OPENID_REDIRECT_URI = "${consoleUrl}/rustfs/admin/v3/oidc/callback/default";
        RUSTFS_IDENTITY_OPENID_SCOPES = "openid,profile,email,groups";
        RUSTFS_IDENTITY_OPENID_GROUPS_CLAIM = "groups";
        RUSTFS_IDENTITY_OPENID_DISPLAY_NAME = "Pocket ID";
        # At home it resolves to a private address, which RustFS otherwise refuses.
        RUSTFS_OUTBOUND_ALLOW_ORIGINS = issuer;
        # Never RUSTFS_IDENTITY_OPENID_ROLE_POLICY: it gives every login its policy. The group rustfs-admins has consoleAdmin
        # inside RustFS (docs/servers/nas-rustfs.md, "Login").
      }
      # Any two of the four disks hold everything.
      // lib.optionalAttrs (!trial) { RUSTFS_STORAGE_CLASS_STANDARD = "EC:2"; };
    };

    # The module's rule would make a directory with the braces in its name. The roots of the filesystems were given to RustFS
    # when they were formatted, and the mount points below them stay root's, so nothing is ever written to the system disk.
    systemd.tmpfiles.settings."10-rustfs" = lib.mkForce { };

    systemd.services.rustfs = {
      # Not RequiresMountsFor: RustFS starts with a disk missing.
      wants = mountUnits;
      after = mountUnits;
      serviceConfig = lib.optionalAttrs trial {
        StateDirectory = trialDir;
        StateDirectoryMode = "0700";
      };
    };

    environment.systemPackages = [ pkgs.rustfs-cli ];

    mySystem.internalCaddy.sites = {
      s3.upstream = "127.0.0.1:9000";
      rustfs.upstream = "127.0.0.1:9001";
    };

    # The root key, for setup and for when Pocket ID is down, and the OIDC client in Pocket ID.
    mySystem.secrets.rustfs-env = {
      values =
        lib.genAttrs [ "access_key" "secret_key" ] (key: {
          path = "hosts/nas/rustfs";
          inherit key;
        })
        // lib.genAttrs [ "client_id" "client_secret" ] (key: {
          path = "cluster-push/pocket-id-rustfs";
          inherit key;
        });
      content = v: ''
        RUSTFS_ACCESS_KEY=${v.access_key}
        RUSTFS_SECRET_KEY=${v.secret_key}
        RUSTFS_IDENTITY_OPENID_CLIENT_ID=${v.client_id}
        RUSTFS_IDENTITY_OPENID_CLIENT_SECRET=${v.client_secret}
      '';
      units = [ "rustfs.service" ];
    };
  };
}
