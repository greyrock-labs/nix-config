# Home environment (home-manager)

How the dotfiles are ported. The old repository is the chezmoi source (`greyrock-labs/dotfiles`); the port
keeps each file byte for byte under `nixos/home/files/` and deploys it from a module, so the parity check can
compare contents. Modules: `nixos/home/shell.nix` (shell and terminal tools) and `nixos/home/private.nix` (git, ssh, secrets).

## Whose is what

`nixos/modules/home.nix` imports `nixos/home/users/<name>.nix` for the machine's primary user (`mySystem.user.name`):

| File | Who | What |
| --- | --- | --- |
| `default.nix` with `apps.nix`, `desktop.nix`, `ffxiv.nix` | every desktop user | browsers, chat, office, media, the Plasma applications, autostart; FFXIV with its trait |
| `users/todd.nix` | Todd | adds `packages.nix` (development, operations, power tools, theme), `shell.nix`, `private.nix`, `vscode.nix`, `plasma.nix` and Fluxer at login |
| `users/andy.nix` | Andy (owner's choice of applications, 2026-12-23) | nothing more: no development tools, no theme, none of Todd's identity or secrets |

What both should have goes in `apps.nix`, anything else in one person's modules. The gaming stack is a trait of the machine, not of the
person. `nixos/modules/users.nix` gives each person the same uid everywhere (todd 1000, andy 1001). Where the primary user is not
the administrator (`mySystem.admin.name`, `todd`), `todd` is a second account with sudo and the SSH keys and without a home
configuration. SSH logins are the administrator's only, and sudo is passwordless for both.

## Parity check

Done on both machines (results in the [status](README.md#status)); the dotfiles repository is archived, its
checkouts and `chezmoi` are removed, and so is the script that ran the check, `scripts/home-parity.sh` (still in the git
history). From a checkout of the old repository it built the flake's `home-files`, listed every file
chezmoi managed and printed `NOT PORTED`, `DIFFERS`, `ONLY IN FLAKE` and a summary. Templates that read a secret are not rendered (rendering would call the secrets
backend with the owner's login) and are compared by hand or by hash. `ONLY IN FLAKE` includes files
home-manager writes itself (fish plugin snippets, generated completions, font and session files).

## Personal data and secrets

This repository is public, so no name, email address, key or secret is in it. The files that hold
them are written by one command, `home-secrets-sync`, which the owner runs; the 1Password app asks for the login. It reads these items of the
vault Infrastructure (each has one consumer) in one call, writes the files only when every value is there, and prints no value:

| Item | Fields | Becomes |
| --- | --- | --- |
| `workstation-dotfiles` | `git_name`, `git_email`, `ssh_public_key`, `ssh_config` | `~/.config/git/private` (included by the git config), `~/.ssh/allowed_signers`, `~/.ssh/config` |
| `sops-age-keys` | `age_keys` | `~/.config/sops/age/keys.txt` |
| `github-mise` | `token` | `~/.config/mise/github_tokens.toml`, which mise reads by itself |

They are the same on every machine, written with mode 600 and replaced atomically. The script is checked with ShellCheck at build time.

`claude-tank-setup` reads Claude Code's own credentials from the vault Agent, with its own service account and not the owner's login:

| Name at the issuer | Issuer | Stored at | Used by |
| --- | --- | --- | --- |
| `claude-code`, a service account that opens the vaults Agent (read) and Kubernetes (read and write) | 1Password, Developer > Service accounts | each machine's keyring (`service onepassword account claude-code`), and the vault Infrastructure | Claude Code's local sessions on the owner's machines |
| `claude-code-local`, a fine-grained token of the GitHub account `greyrock-agent-smith`. Expires 2027-12-28: the owner regenerates it and stores it in the same field | GitHub: that account's fine-grained tokens, or `greyrock-labs` → Settings → Personal access tokens | `op://Agent/agent-github/token` | the same (`tgit` and `tgh`) |
| none, an SSH key; the public part is `nixos/keys/tank.pub` | | `op://Agent/agent-ssh/private_key` | the same (`tssh` and `tscp`) |

The script keeps both on tmpfs and reads them again after 12 hours, because the account has 1,000 requests a day for all machines. A new value is there at once after
`rm $XDG_RUNTIME_DIR/bao-claude-code/github_token` and `claude-tank-setup`. It also logs in to OpenBao with the agent's AppRole, for what is still there, until OpenBao goes.

## Status per slice

| Slice | State |
| --- | --- |
| Shell and terminal: fish, starship, atuin, bat, ghostty, curl, nvim, k9s (now sofka, below), krewfile, yamllint, rtk | ported (this page's first slice) |
| git, gh, mise, ssh, sops, 1Password agent, Claude hook and tank setup | ported; personal data and secrets come from 1Password (above) |
| KWin window rules, OpenRGB user service, autostart entries (`nixos/home/desktop.nix`) | ported |
| VS Code settings and extensions (`nixos/home/vscode.nix`) | ported |
| The Plasma weather widget (`nixos/home/plasma.nix`) | ported |

## Deliberate differences

- `fish/config.fish`: home-manager writes this file (plugin loading, session variables). The dotfiles'
  `config.fish` is its `shellInit`, extended with the shell defaults CachyOS's fish package used to supply
  (aliases, `!!` and `!$`, man pages in bat, timestamped history), minus its pacman, mirror and GRUB aliases.
- `git/config`: identical except that the `[user]` section is replaced by an `[include]` of `~/.config/git/private`.
- `local/bin/claude-tank-setup`: reads 1Password ([above](#personal-data-and-secrets)). The service account's token comes from the keyring with
  `secret-tool`, which `libsecret` in `nixos/home/packages.nix` provides.
- `local/bin/claude-tank-setup` and `claude/ssh-identity-guard.sh`: GitHub only since 2026-12-28, when Forgejo was removed.
  `tgit` is git as `greyrock-agent-smith`: commits are unsigned, and every `greyrock-labs` remote goes over HTTPS with the
  token, also when its URL is an ssh one. `tgh` is `gh` as the same account. The `tank` key only logs in to the hosts. The guard
  blocks plain `gh`, reads included, because it has the owner's login. Run `scripts/test-identity-guard.sh` after every change
  to the guard or the wrappers.
- `local/bin/claude-tank-setup` and `claude/ssh-identity-guard.sh`: fewer blocked calls since 2026-12-30. Of 108 commands the
  guard had blocked in two weeks, most were plain `git fetch`, `ls-remote` or `clone`, or an ssh whose options were in a
  variable. The setup now writes `gh-bin`, where `git` is `tgit`, to the session's `CLAUDE_ENV_FILE`, so plain `git` in a Claude
  Code session is `tgit`; the guard lets those three reads through only when that is the session's last PATH line and `tgit` exists. Git writes must
  still name `tgit`. `tssh` and `tscp` are ssh and scp with the tank key and without the owner's ssh config, and refuse options that would bring in another
  identity, connection or jump host. The guard never rewrites a command: auto mode then discards its review of the call.
  Verified in a throwaway session with the desktop app's own `claude`: `git` was the wrapper, a fetch ran, a push was
  blocked; `tssh` and `tscp` reached dns-02.
- `claude/ssh-identity-guard.sh`: one exception the dotfiles' copy lacked, the owner's decision (2026-12-21). An
  ssh, scp or sftp whose every target is network gear (the switches `*-c08zp`, `*-c08pf`, `*-crs309` and the router
  `office-gw`, with no jump host or proxy) may use the owner's login, because Claude has no key on them. Any other
  target keeps the tank-key rule.
- `claude/ssh-identity-guard.sh` and `claude/shell-skeleton.py` (new, no dotfiles copy): the guard matched ssh and
  git calls against the raw command text, so the word ssh or git inside a quoted string, a comment or a heredoc (a
  jq or Nix expression, a PR body, a Python edit script) was blocked as a call, and so were `command -v ssh`,
  `ssh -G` and `ls /bin/ssh`. It now matches against a skeleton `shell-skeleton.py` prints: quoted strings and
  heredocs that only feed a program are left out, while `sh -c '...'`, `eval`, `rsync -e "ssh ..."`, `$(...)` inside
  double quotes and a heredoc fed to a shell still count; a command it cannot parse is matched raw. A call behind
  variable assignments (`FOO=1 ssh ...`, `env X=1 git push`) or a full path (`/run/current-system/sw/bin/ssh`) is
  now caught, which the old patterns missed. Verified by replaying the ssh and git denials found in Claude Code
  transcripts (the false ones now pass; every real call without tank's key or tgit is still blocked) and 45
  crafted commands, all as expected.
- The mise, sops and ssh files are written by `home-secrets-sync`, so the parity script listed them as
  not ported; they were compared by hash after a sync.
- `autostart/`: Nextcloud, Fluxer, Discord or Discord Phoenix (traits `discord` and `discordPhoenix`), Signal (in the tray), 1Password (1Password trait) and Firefox (trait `firefoxAutostart`, the
  workstation's old autostart list had it) start from entries this
  configuration writes, named `nix-*.desktop`, with the application's name and icon (`myHome.autostart`). One removed
  in System Settings comes back at the next boot or home-manager activation; remove it here instead. The applications' own entries came over in the restore pointing at
  CachyOS paths (`/usr/bin`, `/opt`), and Discord rewrites its own with its unwrapped binary's store path, which
  fails outside the NixOS wrapper (`libglib-2.0.so.0` not found). Entries an application still writes only start a
  second copy, which exits because each allows one instance.
- OnlyOffice (`nixos/home/apps.nix`): "Connect to cloud" -> Nextcloud goes to `files.greyrock.io` without asking for an
  address, on every desktop. The program has no setting for this, so the package is rebuilt with `entryPage` in its
  `providers/nextcloud/config.json`. A script added to its start page (`nixos/home/files/onlyoffice-login.js`) opens the
  login at each start while the user is not signed in; with an empty profile it did (2026-12-24, on Xvfb). "Use graphics
  acceleration" is not set here: it is on unless the user turns it off. The program can then connect to no other Nextcloud, and the Nextcloud button is hidden while
  connected. Each user signs in by hand; in the program's window Pocket ID works with "sign in with a code", the normal
  sign-in did not (the owner, 2026-12-24). The server side is in home-ops (`docs/apps.md`).
- `systemd/user/openrgb.service`: home-manager writes the unit (same settings, sections in another order) and
  `ExecStart` is the Nix store path of `openrgb-with-all-plugins`; the unit exists only with the `openrgb` trait.
  Plasma session restore skips OpenRGB (`excludeApps` in `ksmserverrc`): on 2026-12-25 it started a second copy beside
  the service, in the same second.
- `kwinrulesrc`: identical text; the two FFXIV rules and their order entries exist only with the `ffxiv` trait.
  KDE can no longer rewrite the file (it is a read-only link), so rules are changed in the repository.
- `fish/conf.d/eza.fish`: the commands use the Nix store path of `eza` instead of `/usr/bin/eza`.
- `fish/conf.d/00-env.fish`: identical text; the `SSH_AUTH_SOCK` line depends on the `onePassword` trait where
  the template tested for the 1Password binary. The line is skipped in an SSH login (`SSH_CONNECTION` set): it
  replaced a forwarded agent socket, and on a machine where 1Password is not running `pam_ssh_agent_auth` failed to
  connect and left sudo running as the user after the password (`unable to open /var/db/sudo: Permission denied`,
  `unable to allocate pty`), because its `authfd.c` returns without `seteuid(0)` when `connect()` fails.
- `fish/conf.d/ssh-paste.fish` (new) and `ghostty/config.ghostty` `clipboard-read = allow` (new): fish's Ctrl+V
  reads the clipboard of the machine fish runs on, so over SSH it pasted nothing. In an SSH login (`SSH_CONNECTION`
  set) `fish_clipboard_paste` asks the terminal for its clipboard with OSC 52 instead, reading until the reply ends
  (Ghostty ends it with ESC `\`, not BEL; waiting for BEL cost a 1 s timeout on every paste) or 1 s passes. Ghostty answers
  only with `clipboard-read = allow`, which lets any program in any Ghostty session read the clipboard; the owner
  chose that over Ghostty taking Ctrl+V itself, which would break Claude Code's image paste and Vim's Ctrl+V. Tested
  in a pseudo-terminal: Ctrl+V in an interactive fish sent the query and pasted the reply (BEL and ESC `\`
  terminated), no reply gives up after 1 s.
- `sofka/config.toml` (new): [sofka](https://github.com/nklmilojevic/sofka) from nixpkgs (`home.packages`) replaced k9s on
  2026-12-31. Of the k9s files only the skin is carried over: sofka 0.44.1 has all eight aliases built in, and `sofka import k9s`
  imports none of the plugins, because they paste object names into a shell script. In their place:
  - Suspend, resume and reconcile: the `t` menu, without the `flux` binary. "Reconcile now" only sends the request; the READY
    and MESSAGE columns show the outcome. `flux reconcile` in a shell still waits for it.
  - Suspended objects in every namespace: the filter `suspended=true` with all namespaces shown, `sofka hr -A --filter suspended=true`
    (or `ks`) from a shell. `Ctrl+Z` shows every fault in the current scope, not only suspended objects.
  - mise no longer lists k9s, but keeps a copy it installed, with its shim, until `mise uninstall --all k9s`.
- `mise/config.toml`: adds `all_compile = false`, so mise installs precompiled tools (they run through `nix-ld`)
  instead of compiling them, which fails without a C compiler.
- `fish/functions/bao-login.fish`: the template set `BAO_ADDR` for itself only (`set -lx`); the variable is now set for
  every shell (`private.nix`), so the line is gone. It also keeps the stored login when a lookup
  confirms the `owner` policy and at least 5 minutes left, and opens the browser otherwise; `bao-login --force` always
  logs in. The lifetime is the `owner-cli` role's `token_ttl` in home-ops (`scripts/openbao/nas-owner-login.sh`).
- `fish/conf.d/memini.fish`: not ported; it was all comments and the service is no longer used.
- `fish/fish_plugins` and fisher: replaced by nixpkgs plugins (`done`, `autopair`, `puffer`) and
  `programs.zoxide` (the zoxide.fish plugin wrapped `zoxide init`). `catppuccin/fish` only installed theme
  files; the chosen colours live in `fish_variables`, which the home archive restores.
- The tools listed in `home.packages` come from nixpkgs. The mise-managed tools without a nixpkgs package
  (`kubectl-switch`, `rcp` and others) keep coming from mise once its config is ported. They are
  prebuilt for generic Linux and start through `nix-ld`, which every desktop enables (`nixos/modules/packages.nix`).

## VS Code extensions

`settings.json` is the dotfiles' file, unchanged (VS Code reads it as JSON with comments). The 30 extensions are
the declared ones plus the dependencies VS Code pulled in: 21 come from nixpkgs (their versions follow
`flake.lock`) and 9 are not packaged there and are fetched from the marketplace at the version that was installed,
pinned by hash in `nixos/home/vscode.nix`. To update one of those nine, take the new version, fetch
`https://marketplace.visualstudio.com/_apis/public/gallery/publishers/<publisher>/vsextensions/<name>/<version>/vspackage`
with `curl --compressed`, hash it with `nix hash file --type sha256 --sri`, and replace both values. Renovate does
not track them. The package is Microsoft's `vscode` (unfree), as before, because Remote SSH and Dev Containers
need it.

## Plasma weather widget

The widget the dotfiles fetched as an archive is fetched by `nixos/home/plasma.nix` from the same release, pinned by
version and hash, and linked as `~/.local/share/plasma/plasmoids/com.github.k-donn.plasmoid-wunderground` (all 117
files identical). A new release means a new version and hash in that file; Renovate does not track it. Putting the
widget on a panel and its station settings are Plasma settings, not files, and belong to the open Plasma settings
item in the [status list](README.md#status).

## Video wallpaper

The trait `videoWallpaper` (`nixos/modules/video-wallpaper.nix`) installs
[Smart Video Wallpaper Reborn](https://github.com/luisbocanegra/plasma-smart-video-wallpaper-reborn), a Plasma wallpaper type that plays videos,
built from source in `pkgs/smart-video-wallpaper-reborn`. To give it to another desktop, set `videoWallpaper = true;` in its traits and log out
and in once after the deployment. The videos and the settings are each user's own, not in this repository:

- Desktop: right-click it, Desktop and Wallpaper, wallpaper type "Smart Video Wallpaper Reborn", add the videos.
- Lock screen: System Settings, Screen Locking, Configure Appearance, the same type; it has its own list of videos.

On todds-desktop the processor's AMD graphics decode the video and the NVIDIA card only displays it, without any setting: Qt takes the first
VA-API device, which is the AMD one. Measured 2026-12-26 with a 4K HEVC video at 30 fps on the lock screen: the AMD decoder was busy 23% of the
time (the same as with `LIBVA_DRIVER_NAME=radeonsi` forced), NVIDIA's decoder 0%, one CPU core 7%. The NVIDIA card drew about 14 W more than
without a video, for displaying it.

NVIDIA cannot import the frames the AMD graphics decoded, so on a machine with NVIDIA graphics the module sets
`QT_DISABLE_HW_TEXTURES_CONVERSION=1`: without it Qt logged `eglCreateImage failed for plane 0` for every frame and fell back to copying the
frame, with the same picture and CPU use.

Verified 2026-12-26 on todds-desktop before the merge, in a virtual KWin session with its own home, against the built system: an H.264 test
video played on the desktop (two screenshots three seconds apart show different frames) and on the lock screen (`kscreenlocker_greet
--testing`). That setting took the EGL errors in a 16-second run from 489 to 0. Not tested: the settings dialog and the workstation's Intel graphics.
