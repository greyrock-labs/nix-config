# Inventory of the current install

What the desktop runs today (CachyOS, gathered 2026-12-19), where each part is defined, and what
it becomes in this flake. Machine-readable parts are in [data/](data/).

## Hardware

| Part | Detail | Consequence |
| --- | --- | --- |
| GPU | NVIDIA RTX 5090 plus the AMD integrated GPU | NVIDIA open kernel module, 32-bit graphics for the game |
| Fan/sensor chip | ITE IT8689 Super I/O | out-of-tree `it87` driver with `ignore_resource_conflict=1`, kernel parameter `acpi_enforce_resources=lax` |
| Webcam | Lenovo 500 (`17ef:482f`), a colour and an infrared sensor on separate USB interfaces | trait `faceUnlock`; faces are enrolled per user and are not tracked anywhere |
| System disk | NVMe, btrfs with `@` subvolumes, 4 GB vfat `/boot` | wiped and reinstalled |
| Second disk | NVMe with a Windows NTFS install | left alone |

## The workstation

Gathered from the running workstation (CachyOS) on 2026-12-20 over SSH; its host is `nixos/hosts/todds-workstation`.

| Part | Detail | Consequence |
| --- | --- | --- |
| Machine | Intel NUC 12 Pro (`NUC12WSKi7`), Core i7-1260P | `kvm-intel`, Intel microcode; not `intel-lpmd`: enabled on CachyOS, but it has no configuration for this CPU and exits |
| GPU | Intel Iris Xe only (no NVIDIA) | `mySystem.hardware.intel`: VA-API (`intel-media-driver`), `vpl-gpu-rt`, 32-bit Mesa |
| Network | Intel I225-V wired, AX211 WiFi and Bluetooth | NetworkManager; the WiFi profile lives in `/etc` on CachyOS, not in the home archive, so it is joined again after install |
| Disk | one 1 TB WD_BLACK SN770, btrfs, 4 GB vfat `/boot` | wiped and reinstalled (`disko.nix`) |
| Webcam | Lenovo Performance Camera (`17ef:4839`), a colour and an infrared sensor on separate USB interfaces; replaced the Digital Persona U.are.U 4500 fingerprint reader on 2026-12-28 | trait `faceUnlock`; faces are enrolled per user and are not tracked anywhere |
| Boot | Limine, Secure Boot enabled with user keys | Limine again, Secure Boot on with the owner's keys ([Limine](../limine.md)) |
| Keyboard | Wooting 80HE | no udev rules on CachyOS either, so none here (`hardware.wooting.enable` adds them if the web configurator is wanted) |

Only on the workstation, besides the hardware packages above: `pam-u2f` in the `sudo` PAM stack (not carried over, the
owner's decision 2026-12-20) and Firefox in the autostart list. Every application installed there is already declared
for the desktop. Home folder: 41G, of which about 13G is backed up (the rest is Nextcloud, caches and toolchains).
The dotfiles gave it only the `fingerprint` trait of the per-host ones; face unlock has replaced that.

## Boot and kernel

- Today: Limine with `limine-snapper-sync`, Secure Boot enabled with user keys, `linux-cachyos`
  and an LTS kernel with the open NVIDIA module.
- Kernel command line: `quiet nowatchdog splash` and `acpi_enforce_resources=lax`.
- Target: Limine ([Limine](../limine.md)), Secure Boot on with the owner's keys (see [secure boot](secure-boot.md)). Snapshot boot entries
  and the CachyOS-specific tuning are dropped.

## Desktop

- KDE Plasma 6 with Plasma Login Manager; the colour scheme is chosen in System Settings.
- Enabled services, besides the Plasma and network basics: NetworkManager, systemd-resolved,
  systemd-timesyncd, avahi, bluetooth, ufw, systemd-oomd, `ananicy-cpp`, `coolercontrold`,
  `openrgb-resume`, snapper cleanup, fstrim. Full list: [data/enabled-units.txt](data/enabled-units.txt).
- Plasma settings: the dotfiles repository holds only the FFXIV window rules (`kwinrulesrc`), the
  colour scheme command and a weather widget. The rest (`kdeglobals`, `kwinrc`,
  `kglobalshortcutsrc`, the panel layout, power management, input settings) is not in any
  repository; it is in the home archive and has to be declared (plasma-manager) or restored.
- Application profiles (browsers, Signal, Discord, 1Password, VS Code, OnlyOffice, Nextcloud) are
  not in any repository; they are in the home archive and restored from it.

## Where the current setup is defined

The dotfiles repository (a chezmoi source tree, owner's repository, to be retired) is the source
for most of the system, not only for files in the home directory:

- `.chezmoidata/packages.yaml`: the declared package lists in groups (`common`, and per-host
  groups `coolercontrol`, `fingerprint`, `openrgb`) for pacman, the AUR and VS Code. A copy is in
  [data/packages.yaml](data/packages.yaml). The pacman `common` group is about 60 packages; the
  other roughly 230 of the 287 explicitly installed packages are the CachyOS and KDE base, and the
  gaming stack, which is installed by hand and declared nowhere
  ([data/pacman-explicit.txt](data/pacman-explicit.txt),
  [data/pacman-foreign-aur.txt](data/pacman-foreign-aur.txt)).
- `.chezmoi.toml.tmpl`: the host traits (below) and where secrets come from.
- `.chezmoiscripts/`: `run_onchange` scripts that install packages (pacman, mise, fisher, krew,
  VS Code extensions) and configure the system (next section).
- `.chezmoiexternal.toml`: one downloaded Plasma widget.
- `dot_config`, `dot_local`, `private_dot_*`: the files themselves (fish, neovim, git, gh, ghostty,
  starship, atuin, bat, k9s, mise, VS Code settings, user systemd units, the SSH client config,
  Claude Code settings and hooks, key files).
- Some tracked files are keys (age keys for sops and for a sync tool). They never go into this
  repository; the machine gets them from the owner's 1Password at install time.

### System tweaks the scripts apply

| What | How it is done today | NixOS direction |
| --- | --- | --- |
| sudo approved by the SSH agent | `pam_ssh_agent_auth`, a root-owned `authorized_keys`, `SSH_AUTH_SOCK` kept by sudoers | `security.pam.sshAgentAuth`, sudo `env_keep` |
| Fingerprint for sudo and polkit | `pam_fprintd` first in `sudo`, a full `polkit-1` PAM file | not carried on: face unlock replaced it on every machine |
| NTP servers from DHCP | NetworkManager dispatcher writes a runtime drop-in for timesyncd | `networking.networkmanager.dispatcherScripts` |
| Fan control | `it87` module (`ignore_resource_conflict=1`, loaded at boot), CoolerControl daemon with `config.toml` and `config-ui.json` in `/etc/coolercontrol` | `boot.extraModulePackages`, `programs.coolercontrol`, the two files |
| RGB lighting | `i2c-dev` module, user service `openrgb.service`, system unit that restarts it 3 s after resume | `services.hardware.openrgb`, the unit below |
| Plasma colour scheme | `plasma-apply-colorscheme CatppuccinMochaMauve` | not declared, chosen in System Settings |
| 1Password | desktop app, its SSH agent signs commits (and approved sudo until it became passwordless) | package plus `programs._1password-gui` |

The resume unit, copied from the running system:

```ini
[Unit]
Description=Restart OpenRGB after resume
After=suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target

[Service]
Type=oneshot
ExecStartPre=/usr/bin/sleep 3
ExecStart=/usr/bin/systemctl --machine=<user>@.host --user try-restart openrgb.service

[Install]
WantedBy=suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target
```

The CoolerControl and OpenRGB settings that are not in the dotfiles repository (profiles, plugin
settings) are in the home archive; the daemon's `/etc/coolercontrol` files are in the extras
archive. The device and profile identifiers inside them are hashes of this machine's hardware.

## Host traits

Machines differ only by traits, set once per host. Today they are lists of hostnames in the
dotfiles repository; templates and scripts test the trait, never the hostname.

| Trait | Desktop (Todd's, and Andy's to come) | Workstation | Effect |
| --- | --- | --- | --- |
| workstation (runs the 1Password app) | yes | yes | 1Password config and agent |
| gaming | yes | no | game stack |
| ffxiv | yes | no | FFXIV launcher, helper scripts and window rules; needs gaming (its own trait since 2026-12-23) |
| faceUnlock | yes | yes | face unlock with gaze for the lock screen, the login screen and polkit; a face login also opens KDE Wallet (`nixos/modules/face-unlock.nix`, [enrolling](install.md#4-after-the-first-boot)) |
| coolercontrol | yes | no | `it87`, CoolerControl, `/etc/coolercontrol` |
| openrgb | yes | no | OpenRGB, user service, resume unit |
| comin | yes | yes | comin pulls `main` and switches to it, never reboots (`nixos/modules/comin.nix`, [dependencies](../dependencies.md#how-changes-reach-a-machine)) |
| nodeExporter | yes | yes | node-exporter for the cluster Prometheus, with the metric behind the reboot alert (`nixos/modules/reboot.nix`) |
| sshServer | yes | yes | key-only SSH logins for the administrator (`mySystem.admin.name`) with `nixos/keys/todd.pub` and the agent's `nixos/keys/tank.pub` (`nixos/modules/ssh.nix`) |
| wakeOnLan | yes | yes | wake from a magic packet on the wired network (`nixos/modules/wakeonlan.nix`); needs the firmware setting too |
| homeBackup | yes | yes, with its own bucket | daily restic backup of `/home` to the NAS ([backup](../backup.md)) |
| discord | no (Andy's: yes) | no | Discord's Electron client, started at login (`nixos/home/discord.nix`) |
| discordPhoenix | yes (not Andy's) | yes | Discord Phoenix, started at login (`nixos/home/discord.nix`, [updates](../dependencies.md#discord-phoenix)) |
| firefoxAutostart | no | yes | Firefox starts at login |
| keychron | yes (not Andy's) | yes | udev access for configuring a Keychron keyboard with [Keychron Launcher](https://launcher.keychron.com) in Chrome (`nixos/modules/keychron.nix`) |
| videoWallpaper | yes (not Andy's) | no | the wallpaper type Smart Video Wallpaper Reborn for the desktop and the lock screen (`nixos/modules/video-wallpaper.nix`, [video wallpaper](home.md#video-wallpaper)) |

## Packages

- Declared: [data/packages.yaml](data/packages.yaml).
- Installed by hand and not declared: the gaming stack (Steam, Heroic, Lutris, Wine and Proton
  builds, gamescope, MangoHud, winetricks, protontricks) and the FFXIV launcher.
- AUR packages that need a nixpkgs equivalent or a derivation:
  [data/pacman-foreign-aur.txt](data/pacman-foreign-aur.txt). Their nixpkgs status has not been
  checked yet.
