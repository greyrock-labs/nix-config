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

- The launcher itself. nixpkgs has `xivlauncher`; whether it has the patches the `-rb` build
  carries has not been checked. The fallback is a derivation of the AUR package.
- Compatibility for the binaries the launcher downloads: `programs.nix-ld` with the usual
  graphics, audio and C++ libraries, and `programs.steam` for the container runtime umu uses.
- 32-bit graphics, the NVIDIA open module, Vulkan; `gamescope`, `mangohud` and `gamemode` as the
  owner uses them.
- The helper scripts as files, after a read for hard-coded `/usr/bin` paths.
- The FFXIV KWin window rules (`kwinrulesrc`), a gaming-trait item in the dotfiles repository.

## Rules

- Restore `~/.local/share/dev.goats.xivlauncher` from the [backup](backup-and-restore.md) before
  the first launch, so the launcher does not start a fresh download.
- Do not run the launcher from two systems at the same time on one copy of the directory.
- Whether the game works on NixOS is only proven by launching and logging in on the machine;
  record it in the [status list](README.md#status) when the owner has done it.
