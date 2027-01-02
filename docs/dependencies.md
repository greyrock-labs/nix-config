# Dependency updates

Renovate keeps the repository's dependencies current. Its configuration is `.renovaterc.json5` and
the files in `.renovate/`; it builds on the shared preset `greyrock-labs/renovate-config`, which sets
the branch prefix `renovate-`, labels and the timezone.

## What it updates

| Dependency | Where | How |
| --- | --- | --- |
| Flake inputs (nixpkgs, nixpkgs-stable, home-manager, plasma-manager, disko, lanzaboote, comin, gaze, catppuccin-limine, sops-nix) | `flake.nix`, `flake.lock` | Nix manager, enabled in `.renovaterc.json5` because it is off by default |
| Claude Code (flake input `claude-code`, [sadjow/claude-code-nix](https://github.com/sadjow/claude-code-nix)) | the commit in its `url` in `flake.nix`, and `flake.lock` | Nix manager, in its own pull request that automerges (below) |
| Discord Phoenix, Discord's Rust client (`pkgs/discord-phoenix`) | `tag` and `sha256` in its `package.nix` | zot's regex manager with a custom datasource (`customDatasources` in `.renovaterc.json5`) that reads version and hash from Discord's update feed; automerges ([below](#discord-phoenix)) |
| Its recipe (flake input `nixpkgs-master`, temporary: [below](#discord-phoenix)) | `flake.lock` | lock file maintenance |
| The whole lock file | `flake.lock` | lock file maintenance |
| The Nix container image used for checks and builds | `scripts/nix-in-container.sh` | a regex manager that reads the `# renovate:` comment above the pinned tag and digest |
| Actions used by CI | `.github/workflows/` | the actions manager |
| The caddy-l4 plugin of Caddy with layer4 (`pkgs/caddy-l4`) | `version` in its `package.nix` | a regex manager that reads the `# renovate:` comment above `version` (GitHub tags of `mholt/caddy-l4`); CI fills in `hash` ([below](#package-hashes)) |
| The deSEC DNS provider of Caddy (`pkgs/caddy-desec`) | `version` in its `package.nix` | the same regex manager (GitHub tags of `caddy-dns/desec`); CI fills in `hash` ([below](#package-hashes)) |
| Claude Desktop (`pkgs/claude-desktop`) | `version` in its `package.nix` | the same regex manager (`deb`, Anthropic's apt repository); CI fills in `hash` ([below](#package-hashes)) |
| netboot.xyz's UEFI boot file that dns-01 serves over TFTP (`pkgs/netbootxyz-snponly`) | `version` in its `package.nix` | the same regex manager (GitHub releases of `netbootxyz/netboot.xyz`); CI fills in `hash` (of the release's `netboot.xyz-snponly.efi`) ([below](#package-hashes)) |
| RustFS, the S3 service on the NAS (`pkgs/rustfs`) | nixpkgs, plus the patch `oidc-state-cookie.patch` with the upstream fix for the login through Pocket ID ([rustfs#10670](https://github.com/rustfs/rustfs/pull/10670)) | with nixpkgs; nothing updates the patch. When a nixpkgs update brings a RustFS that has the fix, the patch no longer applies and the build fails: then remove `pkgs/rustfs` and use nixpkgs' package in `flake.nix` (the output `rustfs`) and `nixos/modules/nas/rustfs.nix` |
| Blocky, on the DNS nodes | `nixpkgs-stable`, plus `nixos/modules/dns-node/blocky-timeout.patch`, without which it gives up on plain DNS after two seconds | with `nixpkgs-stable`; nothing updates the patch. Another version than the one named in `nixos/modules/dns-node/blocky.nix` stops the build: see whether `createUpstreamClient` in Blocky's `resolver/upstream_resolver.go` still lacks the timeout, then change the version there or drop the patch |
| CoolerControl's Custom Device plugin, for the NAS's fans (`pkgs/coolercontrol-custom-device`) | `version` in its `package.nix` | the same regex manager (GitLab tags of `coolercontrol/cc-plugin-custom-device`); CI fills in `hash` and `cargoHash` ([below](#package-hashes)) |
| Smart Video Wallpaper Reborn, the video wallpaper of the desktops with the trait `videoWallpaper` (`pkgs/smart-video-wallpaper-reborn`) | `version` in its `package.nix` | the same regex manager (GitHub releases of `luisbocanegra/plasma-smart-video-wallpaper-reborn`); CI fills in `hash` ([below](#package-hashes)) |
| zot, the container registry, for the NAS (`pkgs/zot`) | `tag` and `sha256` in its `package.nix` | a regex manager of its own: datasource `github-release-attachments` (`project-zot/zot`) reads the release's `checksums.sha256.txt` and updates the hash with the tag, so nothing is filled in by hand |
| Fluxer's server image (`ghcr.io/fluxerapp/fluxer`), run on fluxer in `virtualisation.oci-containers` | `image` in `nixos/modules/fluxer/default.nix` | a regex manager that reads the `# renovate:` comment above the pinned tag and digest in `nixos/**/*.nix`; never automerges (`.renovate/autoMerge.json5`) |

A flake input whose `url` names a tag (`comin`, `gaze`, `lanzaboote`) gets no updates: Renovate reads a version only for nixpkgs and a commit only when the `url` has one
(`lib/modules/manager/nix/extract.ts`), and lock file maintenance stays on the tag. Move those by hand. `catppuccin-limine` (Limine's colours) and `sops-nix` have no tag, so lock file maintenance moves them. A package that is only a flake input elsewhere and
should follow its releases goes in `pkgs/`. A package that only fetches a file of a GitHub release can have its hash updated too, as zot's is: write `tag` as GitHub has it and
`sha256` in hex under the `# renovate:` comment.

Claude Desktop (`pkgs/claude-desktop`) is not in nixpkgs. Renovate's `deb` datasource reads the newest version from Anthropic's apt
repository, whose suite, component and architecture are in the `registryUrl` of the `# renovate:` comment. The update automerges once the
`Flake check` has built it. The package's patches stop the build when the app's code no longer matches them, so an upstream change fails
in CI, not on a machine.

One of those patches lets links open: the app replaces its own `PATH` with a fixed list of root-owned system directories, without
`/etc/profiles/per-user/<user>/bin`, where Home Manager puts Firefox, so `xdg-open` failed with "Could not find the program 'firefox'". The
patch adds that directory (2026-12-25: a process started by the app finds `firefox` with the patch and not without it).

The libraries the app opens at run time are in its binaries' RUNPATH (`appendRunpaths`), never in `LD_LIBRARY_PATH` in the wrapper: Firefox
inherited that, loaded the package's older NSS and exited with "version `NSS_3.126' not found" (2026-12-25).

Caddy with layer4 (`pkgs/caddy-l4`) and Caddy with the deSEC DNS provider (`pkgs/caddy-desec`) are each nixpkgs'
`caddy` built with `caddy.withPlugins` and one plugin pinned to a release (`caddy-l4`, `caddy-dns/desec`). Each one's `hash` covers the vendored source of Caddy and its plugin together, so it changes when Renovate moves
the plugin's `version` and also when lock file maintenance moves nixpkgs to a new Caddy release. CI fills it in either way.

## Discord Phoenix

The Electron client cannot switch to Phoenix here: nixpkgs builds `discord` with `disableUpdater`, and with `disableUpdates = false` it exits at
startup with "Cannot find module 'discord_desktop_core'" (1.0.173, 2026-12-27). So Phoenix is a package of its own, and each client has a trait (`discord`, `discordPhoenix`; `nixos/home/discord.nix`).

A Phoenix build expires about two weeks after it was made: 2.0.101989, uploaded 2026-12-18, showed "This build expires in 4 days" on 2026-12-27. It has
no updater in the Nix store, and nixpkgs' package reaches the desktops only with a lock file update that waits for the owner. `pkgs/discord-phoenix` therefore
takes nixpkgs' recipe and sets the version itself; Renovate moves it from the feed Discord's own updater reads, and the update automerges once the `Flake check`
has built it. Drop `pkgs/discord-phoenix` for nixpkgs' package only when Discord's builds no longer expire.

The recipe was merged into nixpkgs on 2026-12-27 and `nixos-unstable` did not have it yet, so it comes from the input `nixpkgs-master`, built with our own
packages. `flake.nix` prefers our nixpkgs' recipe, so that switch happens by itself with the lock file update that brings it. Removing the input is then left:
`lib.notices` in `flake.nix` has a line for it from that moment, and `scripts/closure-diff.sh` puts it under "To clean up" in the comment CI posts on every pull
request that changes `flake.lock`. It is a notice and not a failing check, because a check would block the very update that brings the recipe.

## Package hashes

Renovate moves a package's `version` but cannot compute a Nix hash. The first step of the `Flake check` job
(`scripts/ci-package-hashes.sh`) does: it runs `scripts/update-package-hashes.sh` and, when a hash changed, commits it to the pull
request's branch as the commit App. The checks then run again on that commit, so the hash is part of the diff, and an update that automerges
does so without anyone touching it. To fill in hashes locally, run `scripts/update-package-hashes.sh` after changing a `version`.

- It covers every `pkgs/*/package.nix` with a `# renovate:` comment directly above `version` and hashes written as `"sha256-..."`, so a new
  package of that shape needs nothing more. zot (Renovate updates its hash) and XIVLauncher (no `# renovate:` comment) are not covered.
- It recomputes hashes only when the pull request changes the package's `version`, or changes `flake.lock` and the package uses
  `caddy.withPlugins`. A hash that stops matching for another reason, such as a release replaced upstream, still fails the build.
- It puts a fake hash in first and reads the real one from Nix's error. An old hash is not a safe test: when the store still has the old
  download, Nix uses it for the new version and the build passes (reproduced 2026-12-25 with netboot.xyz: "3.0.2" built with 3.0.3's file).
- `.renovaterc.json5` lists the App's address in `gitIgnoredAuthors`; otherwise Renovate treats the branch as edited by hand and neither
  rebases nor merges it (`isBranchModified`, `lib/util/git/index.ts`).

Two scripts share the work: the step stages the change, and `scripts/ci-commit.sh` commits and pushes it. The push uses a token of
the commit App, because GitHub starts no workflows for what the job's automatic token pushes, so the required check would never run on
that commit. The [DNS records](dns-records.md) are committed the same way:

| Name at the issuer | Issuer | Stored at | Used by |
| --- | --- | --- | --- |
| `greyrock-nix-config-ci` | GitHub App of the organization `greyrock-labs` (Settings, Developer settings, GitHub Apps), installed on `nix-config` only, contents: write | this repository's Actions secret `COMMIT_APP_PRIVATE_KEY` and variable `COMMIT_APP_CLIENT_ID` | the commit step of the `Flake check` job |

Any workflow on a branch of this repository can read an Actions secret, so the App may write contents and nothing else, and it is not
on the bypass list of `main`'s ruleset.

## Two nixpkgs releases

The desktops are built from `nixpkgs` (`nixos-unstable`), the servers from `nixpkgs-stable` (a release branch, `nixos-YY.MM`): `mkDesktop` and
`mkServer` in `flake.nix`. home-manager and gaze follow unstable, so the modules that need them (`nixos/modules/desktop.nix`) are imported on
desktops only. A module both kinds import has to evaluate on both releases, which the `Flake check` proves. Each package in the flake's `packages` is built
from the release of the machines that use it.

Lock file maintenance moves both to the newest commit of their branch, but nothing moves the servers to a new release: a release gets updates for about seven
months, so change the branch in `flake.nix` by hand when the next one is out, read its release notes for the services in
[servers](servers/README.md#what-runs-where-and-its-nixos-replacement), and leave every `system.stateVersion` as it is. Never move a server to an older release than it ran
without comparing the versions of what holds state (Technitium, Kea, OpenBao, Caddy, Gatus, RustFS).

## How changes reach a machine

A host with the `comin` trait (`nixos/modules/comin.nix`) runs [comin](https://github.com/nlewo/comin), which polls
`main` of `https://github.com/greyrock-labs/nix-config.git` every minute and switches to the host's configuration
(`nixosConfigurations.<hostname>`) when it moves, so a merged pull request, including a Renovate one, is applied within
minutes. It builds what `flake.lock` on `main` pins, mostly downloading it from the cache that CI fills, and never
reboots: a new kernel or initrd takes effect at the next reboot, and `comin status` shows `Need to reboot: yes` until
then. After a switch from `main`, comin's post-deployment hook also sets `/nix/var/nix/profiles/system` to the
deployed system and runs its `switch-to-configuration boot`, because comin keeps its own profile
(`system-profiles/comin`) and leaves the system profile behind: with lanzaboote, which read only that one, a reboot without the hook
started the last generation built by hand (seen 2026-12-21: comin had deployed kernel 7.3.9, the reboot came up on
6.18.68). The boot menu keeps the newest 10 generations. On a machine with a graphical session comin's desktop notifications
(building, deployed, reboot needed) stay in Plasma's notification history, the bell in the system tray, until the next
login: comin is patched (`pkgs/comin/notification-history.patch`) to send them with the desktop-entry hint `comin`, which
names a hidden `comin.desktop`, because Plasma keeps only notifications that name an installed desktop entry. Some servers switch 30 minutes after the others ([waves](servers/README.md#deployment-comin)). A failed build or switch leaves the running system as it was. `comin status` shows the deployed commit and the
last deployment; `journalctl -u comin` shows the runs; a machine that was asleep or off catches up at its next poll.
Each host also follows its own `testing-<hostname>` branch: a commit pushed there (on top of `main`) is applied to that
machine only, with `switch-to-configuration test` (gone after a reboot), and the machine returns to `main` once `main`
moves past it. Other branches and local checkouts are not applied; test those with `nixos-rebuild` by hand.

## Policy

- All flake inputs go into one pull request (`.renovate/groups.json5`): each one rewrites
  `flake.lock`, so separate pull requests would conflict.
- Flake input and lock file updates never automerge (`.renovate/autoMerge.json5`), and neither does Fluxer's image. The `Flake check` CI
  job builds every host, boots the NAS and a desktop's boot loader in VMs ([CI](ci.md)) and, because `flake.lock` changed, comments on the pull
  request with each host's package changes against `main` (`nvd diff`, one comment updated on each push); it does not
  boot the hosts themselves, so the owner reviews these and decides. Other updates follow the shared preset (automerge once CI passes).
- Claude Code is the exception to the two rules above: the input `claude-code` gets its own pull request, which automerges once the
  `Flake check` has built every host. It is one user package, and nixpkgs ships Anthropic's releases days after
  sadjow/claude-code-nix does, which is why the input exists. Renovate updates a single flake input only when its commit
  is pinned in `flake.nix` (`lib/modules/manager/nix/extract.ts`: an input without `rev` gets only `lockedVersion`,
  moved by lock file maintenance), and with no branch named it follows the repository's default branch (`HEAD`,
  `getDigest` in `lib/modules/datasource/git-refs/index.ts`). So the `url` carries the commit; never drop it.
- The `Docs check` workflow skips Renovate branches: a version bump documents nothing.

## Checking an update locally

Run `scripts/flake-check.sh` on the Renovate branch (see [AGENTS.md](../AGENTS.md#validation)). To see
what an input update changes in the built systems, run `scripts/flake-diff.sh` on the branch: it builds every host
before and after (mostly from the caches) and prints the same per-host `nvd diff` CI posts.
