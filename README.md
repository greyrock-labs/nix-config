# nix-config

NixOS flake for two personal desktops and seven home servers, all deployed from `main` by
[comin](https://github.com/nlewo/comin):

- **Desktops:** `todds-desktop`, `todds-workstation` and `andys-desktop` (not installed yet). The system, the desktop and the user dotfiles
  (home-manager) are all declared here.
- **Servers:** `tailscale-exit-01`, `dns-01`, `dns-02`, `resolver-01`, `resolver-02`, `public-edge` and `fluxer`.
  Their services run as NixOS modules, except Fluxer itself, which is a container. What each one does: [docs/servers/README.md](docs/servers/README.md#hosts).

The NAS still runs TrueNAS; its configuration (`nixos/hosts/nas`) is written and not installed yet: [docs/servers/nas.md](docs/servers/nas.md).

Work happens on branches and pull requests. `main` is what the machines run: comin on each one polls it and switches
to what was merged, so a merge is a deployment.

All documentation is indexed in [docs/README.md](docs/README.md); repository policy for people and agents is in
[AGENTS.md](AGENTS.md).
