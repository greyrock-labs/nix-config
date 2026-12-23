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
  # The primary user and, where that is someone else, the administrator. Neither has a password here: a desktop's user sets
  # one at the install, and an account without one only logs in with an SSH key.
  users.users =
    lib.genAttrs
      (lib.unique [
        cfg.user.name
        cfg.admin.name
      ])
      (name: {
        uid = uids.${name};
        isNormalUser = true;
        extraGroups = [ "wheel" ] ++ lib.optional config.networking.networkmanager.enable "networkmanager";
        shell = pkgs.fish;
      });

  # The login shell must be enabled system-wide for the user to be able to log in with it.
  programs.fish.enable = true;
}
