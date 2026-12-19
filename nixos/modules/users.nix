{ config, pkgs, ... }:
let
  name = config.mySystem.user.name;
in
{
  users.users.${name} = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
    ];
    shell = pkgs.fish;
  };

  # The login shell must be enabled system-wide for the user to be able to log in with it.
  programs.fish.enable = true;
}
