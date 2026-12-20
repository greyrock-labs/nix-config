# Decisions

Each decision says who made it. "Proposed" means an agent suggested it and the owner has not
confirmed it; change it here when the owner decides otherwise.

## Decided by the owner

| Date | Decision | Why |
| --- | --- | --- |
| 2026-12-19 | Replace CachyOS with NixOS on the desktop, as a fresh install on the dedicated system disk; back up first, then wipe | Simplest and cleanest; the disk holds nothing else |
| 2026-12-19 | Secure Boot off during and after the install; boot manager is the NixOS default (systemd-boot) | Avoids key enrollment (lanzaboote) while the 5090 driver and the install are new |
| 2026-12-19 | Two machines in this repository, desktop and workstation; no servers | The workstation is the desktop minus a few traits |
| 2026-12-19 | The dotfiles move into this flake and the separate dotfiles repository is retired | One declarative source |
| 2026-12-19 | Everything custom must be reproduced, and documentation is kept current so another agent can continue | The owner may switch agents |
| 2026-12-19 | The backup is rsync over SSH to the NAS | The archive is too large for Nextcloud |
| 2026-12-19 | The repository is public: no secrets, private addresses or personal data in it | Owner's choice of host visibility |

## Proposed

| Decision | Why |
| --- | --- |
| Repository layout: `flake.nix` with one host-building helper, `nixos/global.nix` for the baseline, `nixos/hosts/<host>/default.nix` for hardware and feature toggles, `nixos/modules/` for features behind a custom option namespace, `nixos/home/` for home-manager, plus `lib`, `overlays`, `pkgs` | Small hosts, features reused by both machines |
| home-manager as a NixOS module, one profile with per-host trait overrides | Carries the dotfiles; the traits above map to options |
| `nixos-unstable` for nixpkgs, with the stable channel as a second input | The 5090 driver, the kernel and Plasma move quickly |
| plasma-manager for the Plasma settings the dotfiles do not hold | Makes the desktop declarative |
| `nix-ld` and the Steam runtime for the downloaded game runtimes | See [ffxiv](ffxiv.md) |
| A `nix flake check` run in a throwaway container as the validation step | Nix is not installed on the current machine |

## Open

- **Secrets on the machines.** Chosen 2026-12-19 for the home environment: the owner's OpenBao, read by
  `home-secrets-sync` after `bao-login` ([home](home.md#personal-data-and-secrets)). Nothing secret or personal is
  committed. System-level secrets, if any appear, are still undecided.
- **SSH-agent approval for sudo.** The dotfiles approve sudo with a key from the 1Password agent
  (`pam_ssh_agent_auth`). The module exists (`mySystem.security.sshAgentAuth.authorizedKeys`) but the
  public key is not in this public repository; until a key is set, sudo takes the fingerprint or the
  password. Where the key should come from is not chosen.
- **Kernel.** The stock kernel is the low-risk default; a CachyOS-style kernel is possible from a
  community flake. Not chosen.
- **`stateVersion`.** The skeleton carries a placeholder (`26.05`) in the desktop host and in the
  home configuration. Set both to the release of the installer used for the first install, once,
  and never change them afterwards.
- **Disk layout.** btrfs subvolumes (to match today) or another layout, and whether snapshots
  matter now that the snapshot boot entries are gone.
- **Where the repository's CI runs.** The docs check workflow needs a Forgejo runner on this
  repository; not verified.
