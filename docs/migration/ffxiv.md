# FFXIV

The game is the one thing that must keep working through the migration.

## How it is installed today

- Launcher: `xivlauncher-rb`, an AUR package (the launcher with extra patches), with Dalamud and
  a large set of plugins. The stock `xivlauncher` package is also installed.
- All state is in one directory, `~/.local/share/dev.goats.xivlauncher` (183 GB), which
  `~/.xlcore` links to: the game files, the wine prefix, Dalamud and its runtime, plugin
  configuration and backups, the launcher settings, and the runtimes the launcher downloaded
  itself (`compatibilitytool/` with wine, dxvk, nvapi and umu; `runtime/` with dotnet).
- Helper scripts (the owner's): `~/.local/share/ffxiv-tools` (environment, game and ACT launch
  scripts) and a checkout at `~/ffxiv-tools`, plus a desktop entry that starts the game and ACT
  together.
- Steam is installed but does not hold this game.
- The launcher's settings include a previous restore backup (`ffxivConfig.before-restore-…`).

## What NixOS must provide

- The launcher itself. nixpkgs' `xivlauncher` is upstream; the RB build is a fork 274 commits
  ahead of it, so `pkgs/xivlauncher-rb/package.nix` is nixpkgs' derivation pointed at the fork
  (branch `RB-patched`, release `rb-v1.4.0.13`, with its `deps.json`). It is exposed as
  `packages.x86_64-linux.xivlauncher-rb` and installed by the gaming trait.
- Compatibility for the binaries the launcher downloads: `programs.nix-ld` with graphics, audio and
  C++ libraries, and `programs.steam` for the container runtime umu uses
  (`nixos/modules/gaming.nix`).
- 32-bit graphics, the NVIDIA open module, Vulkan (`nvidia.nix`); `gamescope` and `mangohud` as
  the owner uses them. `gamemode` is not installed on the CachyOS system, so it is not added. There is no system Wine
  either: nixpkgs' `wineWowPackages.stable` is not in the binary cache and CI ran out of disk building it, and
  the launchers bring their own Wine or Proton.
- The helper scripts as files, after a read for hard-coded `/usr/bin` paths.
- The FFXIV KWin window rules (`kwinrulesrc`), a gaming-trait item in the dotfiles repository.

## Updating the launcher

Set `rev` and `version` in `pkgs/xivlauncher-rb/package.nix` to the new fork commit, then:

```sh
nix-prefetch-github rankynbass XIVLauncher.Core --rev <rev> --fetch-submodules   # new source hash
scripts/nix-in-container.sh build --no-link --print-out-paths .#packages.x86_64-linux.xivlauncher-rb.passthru.fetch-deps
```

Run the printed script with `pkgs/xivlauncher-rb/deps.json` as its argument (it downloads the NuGet
packages). Renovate cannot do this: the source hash and `deps.json` are derived from the commit.
The .NET SDK pins in `package.nix` follow nixpkgs' `xivlauncher`; compare them when the fork's
target framework changes.

## Rules

- Restore `~/.local/share/dev.goats.xivlauncher` from the [backup](backup-and-restore.md) before
  the first launch, so the launcher does not start a fresh download.
- Do not run the launcher from two systems at the same time on one copy of the directory.
- Whether the game works on NixOS is only proven by launching and logging in on the machine;
  record it in the [status list](README.md#status) when the owner has done it.
