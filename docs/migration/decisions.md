# Decisions

Each decision says who made it. The second table holds what an agent chose and the repository uses; the owner can still
decide otherwise, which is then changed here.

## Decided by the owner

| Date | Decision | Why |
| --- | --- | --- |
| 2026-12-19 | Replace CachyOS with NixOS on the desktop, as a fresh install on the dedicated system disk; back up first, then wipe | Simplest and cleanest; the disk holds nothing else |
| 2026-12-20 | Secure Boot on for the desktop, first through lanzaboote and since 2026-12-27 through Limine, with the owner's own keys plus Microsoft's ([secure boot](secure-boot.md)) | CachyOS had it; the install ran without it so the driver and install were proven first. Microsoft's keys keep Windows and the GPU option ROM booting |
| 2026-12-19 | Two machines in this repository, desktop and workstation | The workstation is the desktop minus a few traits |
| 2026-12-19 | The dotfiles move into this flake and the separate dotfiles repository is retired | One declarative source |
| 2026-12-19 | Everything custom must be reproduced, and documentation is kept current so another agent can continue | The owner may switch agents |
| 2026-12-19 | The backup is rsync over SSH to the NAS | The archive is too large for Nextcloud |
| 2026-12-19 | The repository is public: no secrets or personal data in it | Owner's choice of host visibility |
| 2026-12-21 | Internal hostnames and private addresses may be committed | Owner: they are not secret, and home-ops (also public) already has them throughout |
| 2026-12-20 | No off-site copy of the machines' `/home` backup buckets ([backup](../backup.md)) | Owner's choice |
| 2026-12-20 | SSH server with key-only logins for the primary user (trait `sshServer`); the owner's public key is committed as `nixos/keys/todd.pub` | Owner: the key can be in the repository. It is the file home-ops authorized on its hosts (`ansible/todd.pub`, removed in home-ops #1949) and the same key as the sudo approval key (equal hashes, checked 2026-12-20) |
| 2026-12-21 | The agent's key (`nixos/keys/tank.pub`, `op://Agent/agent-ssh/private_key` in 1Password) may log in as the primary user wherever `sshServer` is on | Owner's request. The same file home-ops authorized on its hosts (`ansible/tank.pub`, byte-identical, removed in home-ops #1949); the install and restore of the workstation needed it added by hand |
| 2026-12-26 | Face unlock with [gaze](https://gaze.gundulabs.com) on the desktop (trait `faceUnlock`), at the login screen too, with KDE Wallet opened by a password stored encrypted with the TPM | Owner's request. Whoever passes as the owner at the login screen gets the wallet as well |
| 2026-12-26 | No fingerprint reader on todds-desktop: the `fingerprint` trait is off there and the enrolled print deleted | Owner: face unlock replaces the reader, which gets unplugged |
| 2026-12-27 | andys-desktop: face unlock instead of the fingerprint, Secure Boot, an encrypted disk, and the fan settings from FanControl on its Windows partition | Owner |
| 2026-12-27 | Limine with the Catppuccin theme as the boot loader of the desktops only, moved one at a time ([Limine](../limine.md)) | Owner |
| 2026-12-27 | The desktops suspend after an hour without input at the login screen too (`login-screen-suspend` in `nixos/modules/plasma.nix`) | Owner: the workstation stayed awake after a reboot. KDE's power management runs only once somebody has logged in |
| 2026-12-28 | todds-workstation: face unlock with a Lenovo Performance Camera instead of the fingerprint reader. No machine has a reader any more, so the `fingerprint` trait and its PAM rules are gone | Owner |

## Chosen by an agent, in use

| Decision | Why |
| --- | --- |
| Repository layout: `flake.nix` with one host-building helper, `nixos/global.nix` for the baseline, `nixos/hosts/<host>/default.nix` for hardware and feature toggles, `nixos/modules/` for features behind a custom option namespace, `nixos/home/` for home-manager, `pkgs/` for packages nixpkgs lacks | Small hosts, features reused by both machines |
| home-manager as a NixOS module, one profile with per-host trait overrides | Carries the dotfiles; the traits above map to options |
| `nixos-unstable` for nixpkgs | The 5090 driver, the kernel and Plasma move quickly |
| plasma-manager for the Plasma settings the dotfiles do not hold | Makes the desktop declarative |
| `nix-ld` and the Steam runtime for the downloaded game runtimes | See [ffxiv](ffxiv.md) |
| A `nix flake check` run in a throwaway container as the validation step | It works on a machine without Nix, and CI runs the same scripts |
| `/home` backup (issue 32): restic, as root, daily, to one bucket per machine on the NAS's S3 service; 7 daily, 4 weekly, 6 monthly snapshots; 1% of the data read back after each run ([backup](../backup.md)) | NixOS has a restic module with timers, pruning and checks; S3 on the NAS is where the cluster's backups already go, with one bucket and key per consumer; restic deduplicates, so daily runs upload only changes |
| Colour and infrared must both match for face unlock (`security.level = "high"`, `nixos/modules/face-unlock.nix`), and sudo does not use it | A photo or a screen is a poor substitute for a face in infrared, and a face opens the session, KDE Wallet and, through polkit, 1Password; sudo never asks |

## Open, or settled without a table entry

- **Secrets on the machines.** Since 2027-01-02 for the home environment: the owner's 1Password, read by
  `home-secrets-sync` ([home](home.md#personal-data-and-secrets)). Nothing secret or personal is
  committed. System-level secrets (proposed 2026-12-20, first used by the `/home` backup): a root-only file written once on the
  machine from its own items in 1Password, as `/etc/ssh/agent-auth-keys` is ([backup](../backup.md)).
- **SSH-agent approval for sudo.** The dotfiles approve sudo with a key from the 1Password agent
  (`pam_ssh_agent_auth`). Decided (2026-12-20): the approval is on wherever the 1Password trait is
  (`mySystem.security.sshAgentAuth.enable`), the configuration does not write the approval file, and the key lives in 1Password
  (`ssh_public_key` in `workstation-dotfiles`, vault Infrastructure: the owner compared its fingerprint with the key in the old
  system's `/etc/security/authorized_keys` on 2026-12-20 and they are the same key). It is copied once into the root-owned
  `/etc/ssh/agent-auth-keys` after the first boot ([install](install.md#4-after-the-first-boot)). It is not synced
  into a file the user owns, because that would let any process of the user approve sudo. Until the file exists,
  sudo takes the password. Not in use since 2026-12-23: the owner chose passwordless sudo for
  `todd` on every desktop (`security.sudo.wheelNeedsPassword = false` for the `desktop` trait in
  `nixos/modules/security.nix`), so sudo never asks and any process of the user can become root. The agent
  rule stays configured and applies again if that line is removed; polkit prompts still ask.
- **Kernel.** Decided: desktops boot the newest mainline kernel (`mySystem.boot.latestKernel`, `nixos/modules/boot.nix`),
  servers the NixOS default LTS one. A CachyOS-style kernel from a community flake was not chosen.
- **`stateVersion`.** `26.11` in the desktop host and in the home configuration (2026-12-20: the latest stable
  release; a value older than the installer's release only keeps older defaults, so it is valid whichever netboot
  image is booted). Set once; never change it afterwards.
- **Disk layout.** One ext4 volume (2026-12-20), not btrfs: without snapshots btrfs only adds compression, which
  gains little on game data, and copy-on-write is the wrong default for Wine prefixes and databases. xfs has no
  advantage on one disk and cannot shrink. No snapshots: Nix generations roll back the system but not `/home`, and a
  snapshot on the same disk does not survive its failure, so `/home` is protected by a scheduled backup to the NAS
  per machine instead (issue 32, [backup](../backup.md)). On the desktops it is
  inside LUKS2 with TPM unlock, the owner's choice on 2026-12-26, for andys-desktop on 2026-12-27 ([disk encryption](disk-encryption.md)); the servers are not encrypted.
- **Where the repository's CI runs.** Settled: the `Flake check` on a runner in the home cluster, `nix-config-runner`, everything else on GitHub's
  hosted runners ([cache](../cache.md)).
