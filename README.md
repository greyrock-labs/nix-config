# nix-config

NixOS flake for two personal Linux machines (a desktop and a workstation). The system, the
desktop and the user dotfiles (home-manager) are all declared here.

The repository is being built to replace the desktop's current install. Status, plan and
decisions: [docs/migration/README.md](docs/migration/README.md). The plan to add the home-ops servers
and move every machine to comin: [docs/servers/README.md](docs/servers/README.md). All documentation is indexed in
[docs/README.md](docs/README.md); repository policy for people and agents is in
[AGENTS.md](AGENTS.md).

Work happens on branches and pull requests; `main` is what the machines build from.
