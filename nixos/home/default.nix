{ ... }:
{
  # The user environment shared by every machine. The dotfiles are ported here module by module;
  # see docs/migration/README.md for the parity check.
  home.stateVersion = "26.05";

  programs.fish.enable = true;
}
