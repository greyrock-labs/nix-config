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
- ACT hangs ("not responding") when closed once it has been attached to the game, with the game running or not; it did
  on CachyOS as well, and it closes normally when started without the game. Wine's debugger got no usable stack from
  it, so the cause is not known. `ffxiv-run-both.sh` works around it: when the game has been gone for 10 seconds it runs
  `wineserver -k` on the prefix, which ends ACT, its overlay browser processes and the Wine server. A game restart within
  those 10 seconds keeps ACT. Checked with stand-ins for the game and ACT; not yet in a real session.
- Steam is installed but does not hold this game.
- The launcher's settings include a previous restore backup (`ffxivConfig.before-restore-…`).

## What NixOS must provide

- The launcher runs outside steam-run (`useSteamRun ? false` in the package), as it did on CachyOS. Inside steam-run's
  sandbox every program the game starts hung at startup with one thread and no CPU time: JustBackup's `7zr.exe` (no
  backup since the install), Browsingway's renderer and CEF processes, `dllhost.exe` and `conhost.exe`. The same
  `7zr.exe` started by hand inside the sandbox against the game's Wine server hung too, and outside it finished in
  0.06 s; the game also had its own Wine server apart from ACT's on the one prefix. Launched outside the sandbox with
  nix-ld's library directory on `LD_LIBRARY_PATH` (without it SDL fails with `No available video device`), the game
  ran and JustBackup's 7-Zip compressed (2026-12-20).
- The launcher itself. nixpkgs' `xivlauncher` is upstream; the RB build is a fork 274 commits
  ahead of it, so `pkgs/xivlauncher-rb/package.nix` is nixpkgs' derivation pointed at the fork
  (branch `RB-patched`, release `rb-v1.4.0.13`, with its `deps.json`). It is exposed as
  `packages.x86_64-linux.xivlauncher-rb` and installed by the `ffxiv` trait, which needs the `gaming` trait.
- Compatibility for the binaries the launcher downloads: `programs.nix-ld` with graphics, audio and
  C++ libraries, and `programs.steam` for the container runtime umu uses
  (`nixos/modules/gaming.nix`). The X libraries there are every one Wine's `winex11.so` loads (checked with
  `grep -ao 'libX[A-Za-z0-9]*\.so[.0-9]*'` on it); with only four of them the game ran but ACT, whose windows are
  layered, crashed at start with `Error creating window handle` (2026-12-20).
- 32-bit graphics, the NVIDIA open module, Vulkan (`nvidia.nix`); `gamescope` and `mangohud` as
  the owner uses them. `gamemode` is not installed on the CachyOS system, so it is not added. There is no system Wine
  either: nixpkgs' `wineWowPackages.stable` is not in the binary cache and CI ran out of disk building it, and
  the launchers bring their own Wine or Proton.
- The helper scripts, ported to `nixos/home/ffxiv.nix` (`ffxiv` trait) with the sources in `nixos/home/files/ffxiv/`.
  They are kept at `~/.local/share/ffxiv-tools/` with the same names. Only what NixOS needs changed: `#!/usr/bin/env bash`
  (there is no `/bin/bash`), `$HOME` instead of the user's home path, and `XIVLAUNCHER_PATH` pointing at the
  `xivlauncher-rb` package (`/nix/store/…/bin/XIVLauncher.Core`) instead of `/opt/xivlauncher-rb/`. Sourcing the old and
  the ported environment file in clean shells gives the same 13 other exported variables (checked 2026-12-20). The
  Wine build name (`wine-xiv-staging-fsync-git-…`) is one variable at the top of `ffxiv-env-setup.sh.in`; change it when
  the launcher downloads a newer build. The three desktop entries (game, ACT, both) are declared as well and look their
  icons up by name in `~/.local/share/icons/hicolor/256x256/apps`. `act_ffxiv.png` comes back with the home archive. The
  installer's downloads of `act.png` and `ffxiv_icon.png` had failed (empty files in the archive; both source URLs return
  404, checked 2026-12-20), so a home-manager activation step extracts them from `Advanced Combat Tracker.exe` and
  `ffxivboot.exe` (the 256x256 PNG icon resource, via `wrestool`) when the file is missing or empty. It also removes
  the installer's restored copies of the desktop entries in `~/.local/share/applications`, which shadowed the declared
  ones and pointed at the empty files. A dry run of the step on the desktop selected the right two resources and
  listed those removals (2026-12-20). After the owner's rebuild the step wrote both icons and removed the copies, and
  the menu showed them once KDE's stale icon cache was dropped (`rm ~/.cache/icon-cache.kcache`, `kbuildsycoca6
  --noincremental`, then a plasmashell restart; 2026-12-20). The upstream
  installer checkout `~/ffxiv-tools` (an Arch and Gentoo setup tool that generated these files) is not ported; it
  stays in the home archive.
- Idle suspend while playing: KDE's power management suspended the desktop on idle with the game running
  (`journalctl`: `suspend requested from client … org_kde_powerd` at 10:36 on 2026-12-22, game in Discord's log),
  because Wine tells the desktop nothing and an AFK character or a controller is no keyboard or mouse input.
  `ffxiv-run-game.sh` and `ffxiv-run-both.sh` re-run themselves under `systemd-inhibit --what=idle` (`inhibit_idle` in
  `ffxiv-env-setup.sh.in`) and then wait until the game client is gone, also when the launcher or ACT closed first.
  KDE honours a logind idle inhibitor: it appears in powerdevil's `ActiveInhibitions` after its 5-second delay
  (checked 2026-12-22 with `busctl --user get-property org.kde.Solid.PowerManagement
  /org/kde/Solid/PowerManagement/PolicyAgent org.kde.Solid.PowerManagement.PolicyAgent ActiveInhibitions`, which
  listed `"idle" "Final Fantasy XIV" "The game is running"` for the ported `ffxiv-run-game.sh` with a stand-in launcher
  while the real game ran). An `idle` inhibitor still lets a suspend asked for by hand go through. Starting
  `XIVLauncher.Core` from its own menu entry bypasses the scripts and gets no inhibitor. Not yet checked: a full idle
  timeout passing in a real session without a suspend.
- The FFXIV KWin window rules (`kwinrulesrc`), a gaming-trait item in the dotfiles repository, here under the `ffxiv` trait.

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
