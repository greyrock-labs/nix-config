{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem;
  # The same person has the same uid on every machine. `media` (2000) and `paperless` (2001) are the NAS's.
  uids = {
    todd = 1000;
    andy = 1001;
  };
in
{
  options.mySystem.consolePasswordFile = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "/var/lib/console-password";
    description = ''
      File with the hash of root's password, for a login at the console when SSH or the secrets do not work. It is written at the
      install and is in no repository. sshd takes no password.
    '';
  };

  config = {
    # The primary user and, where that is someone else, the administrator. Neither has a password here: a desktop's user sets
    # one at the install, and an account without one only logs in with an SSH key.
    users.users = lib.mkMerge [
      (lib.mkIf (cfg.consolePasswordFile != null) {
        root.hashedPasswordFile = cfg.consolePasswordFile;
      })
      (lib.genAttrs
        (lib.unique [
          cfg.user.name
          cfg.admin.name
        ])
        (name: {
          uid = uids.${name};
          isNormalUser = true;
          extraGroups = [ "wheel" ] ++ lib.optional config.networking.networkmanager.enable "networkmanager";
          shell = pkgs.fish;
        })
      )
    ];

    # The login shell must be enabled system-wide for the user to be able to log in with it.
    programs.fish.enable = true;
  };
}
