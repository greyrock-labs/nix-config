{ ... }:
{
  imports = [
    ./apps.nix
    ./desktop.nix
    ./discord.nix
    ./ffxiv.nix
  ];

  # What every desktop user has. nixos/modules/home.nix imports users/<name>.nix, named after `mySystem.user.name`, which
  # imports this and adds what is that person's own; the machine's traits decide the rest (docs/migration/home.md).
  home.stateVersion = "26.11";
}
