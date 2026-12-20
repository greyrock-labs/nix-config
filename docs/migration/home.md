# Home environment (home-manager)

How the dotfiles are ported. The old repository is the chezmoi source (`greyrock-labs/dotfiles`); the port
keeps each file byte for byte under `nixos/home/files/` and deploys it from a module, so the parity check can
compare contents. Modules: `nixos/home/shell.nix` (shell and terminal tools). More come with each slice.

## Parity check

From a checkout of the old dotfiles repository, with `chezmoi` on the PATH:

```sh
scripts/home-parity.sh            # desktop
```

It builds the flake's `home-files`, lists every file chezmoi manages and prints `NOT PORTED`, `DIFFERS`,
`ONLY IN FLAKE` and a summary. Templates that read a secret are not rendered (rendering would call the secrets
backend with the owner's login) and are compared by hand or by hash. `ONLY IN FLAKE` includes files
home-manager writes itself (fish plugin snippets, generated completions, font and session files).

## Status per slice

| Slice | State |
| --- | --- |
| Shell and terminal: fish, starship, atuin, bat, ghostty, curl, nvim, k9s, krewfile, yamllint, rtk | ported (this page's first slice) |
| git, ssh, gh, sops, mise, claude-sync, 1Password agent | not ported: they hold personal data or secrets, see [decisions](decisions.md#open) |
| VS Code settings, KWin rules, Plasma widget, OpenRGB user service | not ported |
| Claude Code hook and the `claude-tank-setup` script | not ported |

## Deliberate differences

- `fish/config.fish`: home-manager writes this file (plugin loading, session variables). The dotfiles'
  `config.fish` is its `shellInit`, with one change: it sources `~/.config/fish/distro-defaults.fish` where it
  sourced the CachyOS fish package's file.
- `fish/distro-defaults.fish` (new): the parts of CachyOS's `cachyos-config.fish` the shell relied on (aliases,
  `!!` and `!$`, man pages in bat, timestamped history). Dropped: the pacman, mirror and GRUB aliases, the
  fastfetch greeting (the dotfiles set an empty greeting afterwards, so it never showed) and the `done.fish`
  source (the plugin comes from nixpkgs).
- `fish/conf.d/eza.fish`: the commands use the Nix store path of `eza` instead of `/usr/bin/eza`.
- `fish/conf.d/00-env.fish`: identical text; the `SSH_AUTH_SOCK` line depends on the `onePassword` trait where
  the template tested for the 1Password binary.
- `fish/conf.d/memini.fish`: not ported, every line is a comment.
- `fish/fish_plugins` and fisher: replaced by nixpkgs plugins (`done`, `autopair`, `puffer`) and
  `programs.zoxide` (the zoxide.fish plugin wrapped `zoxide init`). `catppuccin/fish` only installed theme
  files; the chosen colours live in `fish_variables`, which the home archive restores.
- The tools listed in `home.packages` come from nixpkgs. The mise-managed tools without a nixpkgs package
  (`kubectl-switch`, `fjo`, `rcp`, `claude-sync` and others) keep coming from mise once its config is ported.
