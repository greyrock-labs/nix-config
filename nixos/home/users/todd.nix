{ ... }:
{
  # Todd: the development and operations tools, the shell and editors, and his identity (git, OpenBao, 1Password's SSH
  # agent, Claude Code's `tank` account). The dotfiles were ported module by module, see docs/migration/README.md for the
  # parity check.
  imports = [
    ../default.nix
    ../packages.nix
    ../plasma.nix
    ../private.nix
    ../shell.nix
    ../vscode.nix
  ];

  myHome.autostart.fluxer = {
    name = "Fluxer";
    icon = "fluxer";
    exec = "fluxer-bin --autostart";
  };
}
