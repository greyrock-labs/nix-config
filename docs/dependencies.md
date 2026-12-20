# Dependency updates

Renovate keeps the repository's dependencies current. Its configuration is `.renovaterc.json5` and
the files in `.renovate/`; it builds on the shared preset `greyrock-labs/renovate-config`, which sets
the branch prefix `renovate-`, labels and the timezone.

## What it updates

| Dependency | Where | How |
| --- | --- | --- |
| Flake inputs (nixpkgs, home-manager, plasma-manager, disko, lanzaboote) | `flake.nix`, `flake.lock` | Nix manager, enabled in `.renovaterc.json5` because it is off by default |
| The whole lock file | `flake.lock` | lock file maintenance |
| The Nix container image used for checks and builds | `scripts/nix-in-container.sh` | a regex manager that reads the `# renovate:` comment above the pinned tag and digest |
| Actions used by CI | `.forgejo/workflows/` | the actions manager |

Claude Desktop (`pkgs/claude-desktop`) is not in nixpkgs and Renovate cannot fill in a Nix hash, so a scheduled
workflow keeps it current instead: `.forgejo/workflows/update-claude-desktop.yaml` runs
`scripts/update-claude-desktop.sh` daily, which reads the newest version and each `.deb`'s SHA256 from Anthropic's apt
repository (`Packages` index) into `pkgs/claude-desktop/sources.json`. When that changes it opens a pull request,
set to squash-merge once the Flake check has built it. It pushes and opens the pull request with the
`CLAUDE_DESKTOP_UPDATE_TOKEN` repository secret: Forgejo starts no workflows for what the automatic token does
(`Doer.IsActions()` in `services/actions/notifier_helper.go`, checked in v17.0.4), so the required check would never
run. The package's patches stop the build when the app's code no longer matches them, so an upstream change fails in
CI, not on a machine.

## How changes reach a machine

A host with the `autoUpgrade` trait (`nixos/modules/autoupgrade.nix`) runs `nixos-rebuild switch --refresh --flake
git+https://git.greyrock.io/greyrock-labs/nix-config#<host>` hourly, so a merged pull request, including a Renovate one,
is applied within the hour. It builds what `flake.lock` on `main` pins, mostly downloading it from the cache that CI
fills, and never reboots: a new kernel or initrd takes effect at the next reboot. A failed run leaves the running system
as it was. `systemctl start nixos-upgrade` applies at once; `journalctl -u nixos-upgrade` shows the last run.
Branches and local checkouts are not applied; test those with `nixos-rebuild` by hand.

## Policy

- All flake inputs go into one pull request (`.renovate/groups.json5`): each one rewrites
  `flake.lock`, so separate pull requests would conflict.
- Flake input and lock file updates never automerge (`.renovate/autoMerge.json5`). The `Flake check` CI
  job evaluates the configuration and, because `flake.lock` changed, builds the desktop; it does not boot it, so
  the owner reviews these and decides. Other updates follow the shared preset (automerge once CI passes).
- The `Docs check` job skips Renovate branches: a version bump documents nothing.

## Checking an update locally

Run `scripts/flake-check.sh` on the Renovate branch (see [AGENTS.md](../AGENTS.md#validation)). To see
what an input update changes in the built system, build the configuration on a machine with Nix and
compare it with `nvd diff`.
