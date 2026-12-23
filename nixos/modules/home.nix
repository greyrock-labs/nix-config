{
  config,
  lib,
  inputs,
  ...
}:
{
  # home-manager as a NixOS module: the user environment is built and activated with the system.
  # Desktops only, for the machine's primary user: nixos/home/users/<name>.nix says what that person has.
  config = lib.mkIf config.mySystem.traits.desktop {
    home-manager = {
      useGlobalPkgs = true;
      useUserPackages = true;
      # Files that already exist where home-manager wants to put a link (a restored home archive) are renamed, not fatal.
      backupFileExtension = "pre-nix";
      extraSpecialArgs = { inherit inputs; };
      sharedModules = [ inputs.plasma-manager.homeModules.plasma-manager ];

      users.${config.mySystem.user.name} =
        { osConfig, ... }:
        {
          imports = [ (../home/users + "/${config.mySystem.user.name}.nix") ];
          # Home modules read the machine's traits from the system configuration.
          _module.args.traits = osConfig.mySystem.traits;
          myHome.onePassword = osConfig.mySystem.traits.onePassword;
        };
    };
  };
}
