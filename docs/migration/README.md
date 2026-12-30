# Migration: CachyOS desktop to NixOS

The plan and the current status of replacing the desktop's CachyOS install with NixOS from this
flake, and of folding the user's dotfiles into it. Read this file first, then the pages it links.
It is written so that any agent can continue the work: keep the status below true.

Last updated: 2026-12-23.

## Goal

- Reinstall the desktop from scratch on its dedicated system disk as NixOS, built from this
  flake, with Secure Boot off and the NixOS default boot manager (systemd-boot).
- Everything that is "custom" on the current install ends up declared here: the system, the
  desktop and the user environment. The separate dotfiles repository is retired once the flake
  reproduces it (parity check below).
- A second machine, the workstation, is almost identical to the desktop; differences are host
  traits (see [inventory](inventory.md#host-traits)).
- The FFXIV install must keep working ([ffxiv](ffxiv.md)).

## Pages

- [Inventory](inventory.md): what the current install is, where each part is defined today, and
  what it becomes.
- [Decisions](decisions.md): what was decided, by whom, and what is still open.
- [Backup and restore](backup-and-restore.md): what is backed up, where, how it was verified and
  how to restore it.
- [FFXIV](ffxiv.md): how the game is installed today and what NixOS must provide.
- [data/](data/): machine-readable inventory (declared package data, installed package lists,
  enabled units).

## Status

A box is ticked only when it was verified; the line says how.

### Backup (before anything is wiped)

- [x] Current install inventoried (packages, enabled units, boot setup, kernel parameter, system
  tweaks); 2026-12-19, data in [data/](data/).
- [x] Where the current setup is defined found and read: the dotfiles repository's package data
  and its `run_onchange` scripts (see [inventory](inventory.md#where-the-current-setup-is-defined)).
- [x] Home archive built: 174 GB compressed (221 GB uncompressed), `zstd -t` passed. `tar` exited
  1, which means a file changed while it was read (live application files).
- [x] Extras archive built (326 MB) and copied to the NAS: the bytes rsync reported (325,699,111)
  equal the archive plus its checksum file (325,698,988 + 123).
- [x] Home archive copied to the NAS: rsync reported 173,977,582,661 bytes, the archive plus its
  121-byte checksum file.
- [x] SHA-256 of both archives on the NAS compared with the local checksum files: the owner ran the
  comparison (2026-12-19) and showed the output to the agent: `home MATCH`, `extras MATCH`.
- [x] FFXIV update archive (2026-12-20, 1.1 GB, 973 files changed under the launcher directory after the
  home archive; built with the game and launcher not running, `zstd -t` passed) copied to the NAS: rsync
  reported 1,117,583,587 bytes, the archive plus its checksum file. The owner ran the hash comparison and
  showed the output to the agent: `MATCH`.
- [x] Documents and Downloads are not archived: the owner confirmed Nextcloud holds them fully
  (2026-12-19).
- [x] Two commits in the old dotfiles repository (local checkout) were never pushed: they are on the
  remote after all. The remote `main` head and the local HEAD are both `e7dd146`, the working tree is
  clean, and the two commits (#33, #34) are in the remote's history (read from Forgejo, 2026-12-19).

### Repository

- [x] Repository created; first commit on `main`.
- [x] Agent policy, docs check hook and CI job, migration docs (the PR that added this page).
- [x] Flake skeleton: `flake.nix`, global module, desktop host, home-manager wiring.
  `nix flake check --no-build` passed in the validation container (2026-12-19); the desktop
  configuration evaluates with no warnings and no failed assertions. The host's hardware file is a
  placeholder to be replaced at install.
- [x] Desktop host: disk layout, systemd-boot, NVIDIA open driver, Plasma 6, networking, the
  system tweaks listed in the inventory. Declared and evaluated (2026-12-19, 2026-12-20; rendered PAM stacks, kernel
  modules, units and dispatcher checked; the NVIDIA driver resolves to 620.85.02 with the open module, which the RTX 5090
  needs; built by CI; none of it run on hardware, so the first-boot checks are in [install](install.md#4-after-the-first-boot)): fingerprint for sudo and polkit
  (`nixos/modules/security.nix`), NTP from the DHCP lease (`time.nix`), `it87` with its modprobe
  option and CoolerControl seeded from the repository (`coolercontrol.nix`), `i2c-dev` and the
  OpenRGB restart after resume (`openrgb.nix`). Disk layout (`disko.nix`, the 2 TB disk by its by-id
  path), the hardware file and zram swap are in too; the disko script was built, not run, and
  mentions only that disk ([install](install.md)). SSH-agent approval for sudo is in (`sshAgentAuth.enable` follows the 1Password trait; the key is installed once after the first boot, [decisions](decisions.md#open)).
  Checked on the installed desktop (2026-12-20): `nvidia-smi` shows the RTX 5090 on 620.85.02; the session is Plasma
  on Wayland (`loginctl show-session`, `Type=wayland`); the approval key is installed and `sudo true` after `sudo -k`
  passed with `pam_ssh_agent_auth: matching key found` in the journal; polkit (`timedatectl set-ntp true`) took the
  fingerprint; `it8689` reports six fan speeds and six temperatures with every PWM in manual mode under CoolerControl.
- [x] Packages: every declared and installed package mapped to nixpkgs, replaced or dropped, and declared (2026-12-19):
  `nixos/modules/packages.nix` and `services.nix` (system tools, fonts, the options that replaced packages),
  `nixos/home/packages.nix` (applications, development tools, Plasma applications), the
  gaming and ffxiv traits and `pkgs/xivlauncher-rb`. `docs/migration/tools/check_packages.py` proves all 324 names are declared,
  dropped, mapped to an option or listed with a reason in `data/package-exceptions.txt`; the home, system and font
  lists evaluate (93, 358 and 21 packages). `claude-desktop` is not in nixpkgs, so `pkgs/claude-desktop` builds it from Anthropic's Debian package ([dependencies](../dependencies.md)); `fluxer` is `fluxer-bin`, the stable
  channel, which nixpkgs has; `chatgpt` (the ChatGPT desktop app, not on the old system) is added at the owner's request; the boot splash is Plymouth with the NixOS `nixos-bgrt` theme (`mySystem.boot.splash.enable`). The
  btrfs snapshot policy (snapper on CachyOS) is dropped: the system disk is ext4 and `/home` gets a backup later
  ([decisions](decisions.md#open)).
- [x] home-manager: all dotfiles ported; parity check run on the desktop (2026-12-20): 118 files identical, 6 differing
  for stated reasons (`eza.fish`, `config.fish`, `bao-login.fish`, `git/config`, `openrgb.service`, `claude-tank-setup`, see
  [home](home.md#deliberate-differences)), 8 absent on purpose (six written by `home-secrets-sync`, `memini.fish`,
  fisher's plugin list), 0 unexplained. The six synced files are compared by hash after the first sync, on the
  installed machine. Workstation (2026-12-21, `scripts/home-parity.sh todds-workstation` on the installed machine): 117
  identical, 6 differing for stated reasons (as the desktop, without `openrgb.service` (no `openrgb` trait) and with
  `mise/config.toml`, changed after the desktop's run), 8 absent on purpose, 0 not ported. The six synced files,
  compared by hash with chezmoi's rendering: four identical, `sops/age/keys.txt` and `.ssh/config` identical apart from
  blank lines and trailing spaces.
- [x] FFXIV: launcher, runtime libraries, scripts. Declared (2026-12-19): `xivlauncher-rb` derivation
  (fork `rb-v1.4.0.13`), `nix-ld`, Steam, gamescope, MangoHud, Lutris, Heroic and umu in the
  gaming trait and the KWin window rules (`nixos/home/desktop.nix`); evaluated and built by CI, not launched. Since 2026-12-23
  the launcher, the scripts and the window rules are in the `ffxiv` trait, which needs `gaming`.
  The helper scripts and the three desktop entries are ported (`nixos/home/ffxiv.nix`, [ffxiv](ffxiv.md)).
  Launched on the installed desktop (2026-12-20): game logged in with Dalamud, ACT with its four plugins via
  `ffxiv-run-both.sh`. It needed every X library `winex11.so` loads in `nix-ld` (#37; ACT died with
  `Error creating window handle` without libXrender); the restored DLSS links in the game folder and Wine prefix
  pointed at CachyOS's `/usr/lib64/nvidia/wine` and were repointed by hand to `/run/opengl-driver/lib/nvidia/wine`
  (a one-time restore fix).
- [x] OpenRGB and CoolerControl: system side in the Desktop host item, the user `openrgb` service in
  `nixos/home/desktop.nix`. Evaluated and built by CI. Checked on the desktop (2026-12-20): after `systemctl suspend`
  the board's own lighting shows for a few seconds, then `openrgb-resume` restarts the service and the Default profile
  returns (owner observed). The first try did nothing because the service had been quit and `try-restart` skips a
  stopped unit; the unit now uses `restart`.
- [x] Secrets mechanism for the home environment: OpenBao through `home-secrets-sync` ([home](home.md#personal-data-and-secrets)).
  Built and ShellCheck-clean; not yet run against OpenBao (the owner created `kv/workstation/dotfiles-private` on 2026-12-19;
  the first run is after install).
- [x] Plasma settings that the dotfiles do not hold (see inventory) restored: theme, colour scheme, cursor
  and wallpaper are not declared, they are chosen in System Settings; the configuration (`kdeglobals`, `kwinrc`,
  `kglobalshortcutsrc`, `plasma-org.kde.plasma.desktop-appletsrc`, `plasmashellrc`, `kcminputrc`, `ksplashrc`,
  `kwinoutputconfig.json`) is in the home archive (checked in the local copy on 2026-12-19) and comes back with the
  restore. Checked after install: panel layout, shortcuts, input and output settings.

### Install (owner)

- [x] Install plan agreed (disk layout, media); Secure Boot disabled in firmware. `bootctl status` on the
  installed desktop: `Secure Boot: disabled` (2026-12-20).
- [x] System disk wiped and NixOS installed from this flake. Running from it on 2026-12-20: `/` is ext4 on the
  2 TB disk, `/boot` vfat, per `disko.nix`.
- [x] Backup restored; first boot checked; FFXIV launches and logs in. 2026-12-20: home and FFXIV archives
  extracted, `home-manager-todd` active after the rebuild, owner logged in to the game.
- [x] Secure Boot on the desktop ([secure boot](secure-boot.md)): lanzaboote signs the boot chain with the owner's
  keys, enrolled with Microsoft's; `bootctl status` shows `Secure Boot: enabled (user)` (2026-12-20).
- [x] Windows in the desktop's boot menu: copy its boot files to the NixOS ESP ([secure boot](secure-boot.md#windows-in-the-boot-menu)).
  Checked 2026-12-21: systemd-boot's `LoaderEntries` variable lists `auto-windows`, and `efibootmgr` has a Windows Boot
  Manager entry on the NixOS ESP's partition. Since 2026-12-27 [Limine](../limine.md) starts Windows from its own ESP and the copy is gone.
- [x] Hosts named after their owner, so a later `andys-desktop` is not confused with this one: the desktop's configuration
  and hostname are `todds-desktop` (`nixos/hosts/todds-desktop`), the workstation's `todds-workstation`. Checked
  2026-12-21: the desktop's `hostname` is `todds-desktop`, its running system is `nixos-system-todds-desktop-…` and
  its hourly `nixos-upgrade` last ended `Result=success`; the workstation's `hostname` is `todds-workstation`.
- [ ] Andy's desktop (`nixos/hosts/andys-desktop`, [who has what](home.md#whose-is-what)): the same as todds-desktop with an RTX 4090 instead of
  the 5090 (owner). The host is declared, evaluated and built in CI (2026-12-23); nothing was read from the machine. Open, at the install:
  - [ ] the system disk's by-id path in `disko.nix`; other disks and Windows noted in [install](install.md). The install wipes the whole
    system disk: Windows must be on another one, since the fan settings are read from it afterwards. If it is on the same disk, stop and
    copy FanControl's folder off first;
  - [ ] the recovery passphrase made in the owner's 1Password, then the disk encrypted by the install itself
    ([disk encryption](disk-encryption.md#andys-desktop));
  - [ ] Windows in the boot menu: `mySystem.boot.limine.windowsEsp` set to the partition UUID of Windows' ESP on its own disk
    (`lsblk -o NAME,SIZE,PARTTYPENAME,PARTUUID`; [Limine](../limine.md));
  - [ ] hardware compared with `hardware.nix` (`nixos-generate-config --show-hardware-config`), the fan chip with `it87`:
    drop the setting for what it does not have;
  - [ ] face unlock, no fingerprint (owner, 2026-12-27): the webcam's id from `lsusb` against `faceUnlock.camera`, which assumes todds-desktop's
    Lenovo 500 (`17ef:482f`); then Andy's face enrolled ([install](install.md#4-after-the-first-boot), step 3);
  - [ ] Andy's data backed up first ([backup and restore](backup-and-restore.md)); passwords set for `andy`, and for `todd` if he should log in at the desk;
  - [ ] `/etc/restic/home.env` for `homeBackup`, from its own two OpenBao paths ([backup](../backup.md), step 4); the unit fails until then;
  - [ ] DHCP reservation and name `andys-desktop.internal.greyrock.io`, and the machine in home-ops' comin and node-exporter-desktops scrape configurations;
  - [ ] Secure Boot: keys made, `boot.secureBoot.enable = true` merged, keys enrolled, switched on in the firmware
    ([secure boot](secure-boot.md#turning-it-on)); `bootctl status` shows `enabled (user)`;
  - [ ] after Secure Boot, not before: the TPM enrolled, a boot without a prompt, and the LUKS header in the backup
    ([disk encryption](disk-encryption.md#andys-desktop));
  - [ ] fans, from his FanControl settings on the Windows partition (owner, 2026-12-27): mount it read-only, find FanControl's
    `Configurations/*.json`, and carry its curves, sensors and header assignments over to CoolerControl; then copy
    `/etc/coolercontrol/config.toml` and `config-ui.json` to `nixos/hosts/andys-desktop/coolercontrol`. Until then that directory is a copy
    of todds-desktop's, whose headers and graphics card ids do not match his: it runs `fan6` on the pump's curve and the other headers on
    fan curves, so do the pump's header first and check every fan's speed.
- [x] Workstation host added (`nixos/hosts/todds-workstation`, [inventory](inventory.md#the-workstation)): Intel NUC,
  no NVIDIA (`mySystem.hardware.intel`: VA-API driver), traits `fingerprint` (since replaced by `faceUnlock`), `onePassword`,
  `autoUpgrade` (since replaced by `comin`, [servers](../servers/README.md) step 1), `homeBackup`, `sshServer`, `wakeOnLan`,
  `firefoxAutostart`; Secure Boot off until after install.
  Its home folder and the dotfiles were compared with what the flake covers (2026-12-20, over SSH): every installed
  application was already declared; Discord moved out of the gaming trait, which the workstation lacks; `pam-u2f`
  is not carried over (owner). `home-secrets-sync` then named the claude-sync path after the hostname (it had read a
  shared `host_id` that named the desktop); both went with claude-sync on 2026-12-27 (#263). Evaluated on 2026-12-20: both hosts' `system.build.toplevel` evaluate,
  and the workstation's rendered sync script had `host_id=todds-workstation`; built on the desktop with `nix build`:
  the system closure, the home environment (ShellCheck of the sync script) and the disko script, which names only
  `/dev/disk/by-id/nvme-WD_BLACK_SN770_1TB_22472N801099`. Not booted yet.
- [x] Workstation backed up before its wipe, into its own restic bucket, `check --read-data` clean and a restore test
  matching ([backup and restore](backup-and-restore.md#the-workstation)). The owner created the bucket
  `restic-todds-workstation` and stored `kv/workstation/backup-todds-workstation` (version 1, the four keys; its S3
  key differs from the desktop's by hash) on 2026-12-20, then ran on the workstation, still CachyOS, and showed the
  output to the agent: repository `b19ac5d6` created; snapshot `815e9ad3` of 133,214 files, 11.248 GiB read
  (5.045 GiB stored) in 0:45; `check --read-data` read all 310 packs, `no errors were found`; `~/.config/fish` restored
  from the snapshot and `diff -r` against the live directory printed `RESTORE MATCH`. Run the backup line once more
  just before the wipe; a later snapshot needs no new check of the earlier data.
- [x] Workstation installed and its home folder restored (2026-12-21). Booted from the NixOS minimal ISO on USB, with
  WiFi (the workstation has no cable where it stands), and installed by the agent over SSH as `nixos`, with the owner's
  go after the disk check (the SN770's serial matched `disko.nix`, no other disk but the stick): disko exit 0, ext4
  `nixos` on `/` and vfat on `/boot`; `nixos-install` printed `installation finished!` (1,822 paths from the cache,
  94 from cache.nixos.org); the installer's WiFi profile was copied into `/mnt/etc/NetworkManager/system-connections`.
  The first boot hung on the check of `/boot`: the FAT held thousands of out-of-range entries in clusters that belong
  to no file, and `fsck.vfat -a`, which systemd runs at boot, never finished on them (the read-only and interactive
  checks did). Cause not found. Fixed by booting once with `fsck.mode=skip`, reformatting the partition
  (`mkfs.vfat -F 32`) and reinstalling the bootloader
  (`NIXOS_INSTALL_BOOTLOADER=1 /run/current-system/bin/switch-to-configuration boot`); the next boots passed the check
  by themselves (`17 files, 16256/1046526 clusters`). Restore: snapshot `d4379b3c` (taken on CachyOS just before the
  install) restored by the agent as the user, without `sudo`, into a staging folder (157,819 files, 11.088 GiB, exit
  0), copied over the home folder with Plasma logged out (`rsync -aHAX`, 134,512 files), home-manager activated again
  (exit 0); the 47 `.pre-nix` files it made (all files the flake manages), the CachyOS autostart and menu entries and
  the rootless podman store (its files had lost their sub-UID owners; `podman system reset`) were removed. After a
  reboot: no failed system or user unit, no coredump, Nextcloud, Fluxer, Discord, Firefox and 1Password autostarted,
  `vainfo` uses the `iHD` driver. After the first boot (2026-12-21): `mise install` (all tools present, `mise ls
  --missing` empty; they start since nix-ld is on every machine, #65), `home-secrets-sync` wrote its eight files
  (owner's output), `/etc/restic/home.env` (root 600, four values) and `/etc/ssh/agent-auth-keys` (root 644) written,
  `fprintd-list` shows `left-index-finger` and `sudo` took it, `claude-sync status` worked (removed since, #263; this agent session moved
  to the workstation through it). Secure Boot on (2026-12-21, [secure boot](secure-boot.md), #68): `bootctl status` shows
  `Secure Boot: enabled (user)`.
- [x] SSH into the desktop with the owner's key (trait `sshServer`, `nixos/modules/ssh.nix`: key-only, no root login,
  only the primary user, port 22 open in the firewall). Applied 2026-12-20, `sshd` active: the owner logged in to
  `todd@localhost` with his key (`KEY LOGIN OK`); without a key, with a key that is not authorized, and as `root` the
  server answered `Permission denied (publickey)` and offered no password method. Login from another machine: the agent
  logged in to `todd@todds-desktop` from the workstation with tank's key (2026-12-21, after the hourly update applied
  `nixos/keys/tank.pub`, #67); before that update the same key was refused (`Permission denied (publickey)`).
- [x] Passwordless sudo for `todd` on both desktops (2026-12-23, `nixos/modules/security.nix`, trait `desktop`;
  [decisions](decisions.md#open)). Applied by comin and verified 2026-12-23:
  `sudo -k; sudo -n true` succeeded on todds-workstation (locally) and on todds-desktop (over SSH).
- [ ] Printing and scanning on both desktops (2026-12-23, `nixos/modules/services.nix`, trait `desktop`): CUPS
  (`services.printing.enable`) with printer discovery through Avahi and Plasma's printer settings, and SANE
  (`hardware.sane`) with the `sane-airscan` backend and Skanpage (`nixos/home/packages.nix`). No vendor drivers: the
  two network printers, a Brother MFC-L8900CDW and a Rollo X1040 label printer, announce driverless IPP (`avahi-browse
  -rt _ipps._tcp`), and the Brother also announces driverless scanning, eSCL from the glass and the duplex feeder
  (`_uscans._tcp`). To verify once comin has applied it, on each machine: `lpstat -e` lists both printers, `scanimage
  -L` lists the Brother, and a page prints and scans.
- [x] Keychron Q3 Max configured from Chrome on both of Todd's desktops (2026-12-24, `nixos/modules/keychron.nix`, trait
  `keychron`; not Andy's): udev rules for [Keychron Launcher](https://launcher.keychron.com). Before the change the
  keyboard's `/dev/hidraw*` nodes on todds-workstation were `root:root` 0600. Applied by comin and
  verified 2026-12-24: `getfacl` on the keyboard's nodes lists `user:todd:rw-` on both machines, and the owner reports that
  Launcher works. A keyboard that was already connected kept its old permissions on todds-workstation until `udevadm
  trigger --action=add` on its nodes; replugging it should do the same.
- [x] sudo over SSH skips the fingerprint, when sudo asks at all (`nixos/modules/security.nix`): a `pam_exec` check before `pam_fprintd` in
  the `sudo` stack exits 0 when sudo runs in a remote logind session, and `[success=1 default=ignore]` jumps over the
  fingerprint, leaving the SSH agent and the password; local terminals (under the user manager, in no session scope)
  keep it. Checked before applying (2026-12-21): the rendered stack is agent, check (order 11390), fingerprint,
  password; the script exits 1 in a local terminal on the workstation and 0 in an SSH session on the desktop
  (`session-5.scope`, `Remote=yes`, `Service=sshd`). Tested after the update (2026-12-21): over SSH on the desktop,
  no agent, sudo asked for the password at once and opened a root session (journal: agent `Failed Authentication`,
  then the command and `session opened` 5 s later, no fingerprint, no `pam_exec` failure, so the check exited 0);
  locally on the workstation with `SSH_AUTH_SOCK` unset it asked for the finger and passed (journal: `pam_exec ...
  failed: exit code 1`, then the command). With the agent available locally, 1Password approves first, as designed.
  Before this change `pam_fprintd` already skipped the SSH session on the desktop (password asked at once before the
  update reached it), so the check mostly makes that explicit; the report that started it came from CachyOS.
- [x] Wake-on-LAN on the desktop (trait `wakeOnLan`, `nixos/modules/wakeonlan.nix`: NetworkManager's global
  `ethernet.wake-on-lan = 64`, magic packet). Before (2026-12-20) the card's wakeup read `disabled` and the wired
  profile's wake-on-lan was `default` with no global value. Applied 2026-12-20: after `nmcli device reapply`,
  `ethtool enp8s0` shows `Wake-on: g` (it supports `pumbg`; it was `d` before). From suspend, tested 2026-12-21: the
  owner suspended the desktop (no ping reply), the agent sent a magic packet from the workstation to the subnet
  broadcast (MAC from the address's NetBox record), the desktop answered ping about 16 s later and its journal shows
  the resume (`openrgb-resume` ran after it). From power-off, tested the same day: the owner shut the desktop down
  (no ping reply), the same packet booted it (ping after about 40 s; `journalctl --list-boots` shows the previous boot
  ending at 11:37:37 and a new one starting at 11:38:41), so the firmware's wake-on-LAN setting is on.
- [x] Scheduled `/home` backup to the NAS, one job per machine (issue 32): the desktop backs up daily with restic to its
  own S3 bucket ([backup](../backup.md), trait `homeBackup`). First run on todds-desktop (2026-12-20): repository
  created, snapshot `2764d48f` of 349,154 files, 207.666 GiB (158.653 GiB stored) in 12:52, `restic check
  --read-data-subset=1%` reported `no errors were found`, unit `Result=success`. Restore test: `~/.config/fish` restored
  from the snapshot and `diff -r` against the live directory found no difference. The workstation backs up to
  `restic-todds-workstation`, the repository its pre-wipe snapshots went to: first run from NixOS (2026-12-21, started
  by the owner, output shown to the agent) every step `status=0/SUCCESS`, snapshot `af743a87` of 130,159 files,
  10.715 GiB (311.305 MiB newly stored) in 0:19; `forget` removed the same-day pre-install snapshot `d4379b3c` and
  kept `815e9ad3` and `af743a87`; the 1% check passed.
- [x] Old dotfiles repository archived after the parity check is clean: the owner archived `greyrock-labs/dotfiles`
  on Forgejo (2026-12-21); the API shows `archived: true`. Afterwards the agent removed the chezmoi checkout, config
  and cache (`~/.local/share/chezmoi`, `~/.config/chezmoi`, `~/.cache/chezmoi`) on both machines, after checking that
  each was clean and its commits were on Forgejo, and the flake dropped `chezmoi` and `scripts/home-parity.sh`.
- [x] WiFi 6 GHz on the workstation. The AX211 joined 6 GHz under CachyOS the morning of 2026-12-21, then stayed
  on 5 GHz under NixOS (LTS kernel 6.18.68, firmware `so-a0-gf-a0-89`, the newest file for the card in
  linux-firmware). The AP announces "Grey Rock" on 6 GHz channel 53 as 5c:83:6c:fb:0e:d0 (reduced neighbour report
  in its 5 GHz beacon, `iw dev wlo1 scan dump -u`), the card's regulatory domain is US with channels 1-233 enabled
  (`iw phy phy0 channels`), and a root `iw dev wlo1 scan freq 6215` (owner, same day) heard no 6 GHz BSS, so the fault
  sits below NetworkManager. Desktops (trait `desktop`) now boot `linuxPackages_latest`
  (`mySystem.boot.latestKernel`, on by default for them; trait `server` keeps the LTS kernel), the same
  7.3 series CachyOS ran. Verified 2026-12-21 after `nixos-rebuild boot` and a reboot: `uname -r` 7.3.9, the
  root scan of 6215 MHz lists 5c:83:6c:fb:0e:d0 and two more 6 GHz APs, and `iw dev wlo1 link` shows "Grey Rock" on
  `freq: 6215.0` at 160 MHz, so the LTS driver was the cause.
- [x] comin deployments boot after a reboot. With lanzaboote, comin's switches never reached the boot menu (comin's
  own profile `system-profiles/comin` versus lanzaboote's `system-*-link`): on 2026-12-21 the workstation rebooted
  into 6.18.68 although comin had deployed 7.3.9 (`comin-3-link`; system profile still at `system-11`). comin's
  post-deployment hook now copies a switch from `main` into the system profile and installs the boot entries
  (`nixos/modules/comin.nix`); it takes effect from the deployment after the one that installs it. Verified
  2026-12-21 with the first deployment after it (#102): comin's profile, `/nix/var/nix/profiles/system` (new
  `system-14`) and `/run/current-system` all point at the same system, and `sudo bootctl list` (owner) shows
  "Generation 14 (Linux 7.3.9) (default)" booting that system's `init`. Not yet booted from, since no reboot was needed.
- [x] comin's desktop notifications stay in Plasma's history (the bell). Without a desktop-entry hint Plasma 6.8.4
  dropped them once the popup closed: on 2026-12-21 test notifications sent with `notify-send -a comin` never reached
  the bell list, with or without a timeout, while the same with the hint `desktop-entry` naming an installed entry
  (visible or `NoDisplay`) did. Fixed by `pkgs/comin/notification-history.patch` (comin's `desktop` command sends
  through notify-send with `desktop-entry: comin`) and a hidden `comin.desktop` (`nixos/modules/comin.nix`). Verified
  the same day on the workstation: the patched binary's `comin desktop --test`, with that entry installed, left its
  notifications in the bell list (seen by the owner).
- [x] SteamOS gaming tuning from Jovian-NixOS in the gaming trait (`nixos/modules/gaming.nix`): the `ntsync` module
  (on 2026-12-21 the desktop had no `/dev/ntsync`), SteamOS's sysctls (`kernel.split_lock_mitigate` 0,
  `net.ipv4.tcp_mtu_probing` 1, `net.ipv4.tcp_fin_timeout` 5; they were 1, 0 and 60) and `scx_lavd` through
  `services.scx-loader` (`/sys/kernel/sched_ext/state` was `disabled`; CachyOS ran no sched_ext scheduler here, only
  `ananicy-cpp`). Jovian's vendor kernel, Mesa and `dmemcg-booster` target AMD graphics and the Deck, so they are not
  taken. Verified on the desktop 2026-12-21 after comin deployed #108 (`comin status`: deployment succeeded, switch):
  `/dev/ntsync` exists (mode 666), `sysctl` reads 0, 1 and 5, `/sys/kernel/sched_ext/state` is `enabled` and
  `/sys/kernel/sched_ext/root/ops` is `lavd_1.1.5_x86_64_unknown_linux_gnu`.
- [x] CachyOS's `cachyos-settings` tweaks that NixOS lacked, for desktops (`nixos/modules/tuning.nix`) and the NVIDIA
  driver (`nvidia.nix`). Values on the desktop before, 2026-12-21: `vm.swappiness` 60 (CachyOS 150 with zram),
  `vm.page-cluster` 3 (0), `vm.vfs_cache_pressure` 100 (50), `vm.dirty_ratio`/`dirty_background_ratio` 20/10 (10/3),
  zram 50% of RAM, 15.2G (all of RAM), THP defrag `madvise` (`defer+madvise`), `kernel.nmi_watchdog` 1 (0),
  `sp5100_tco` loaded (blacklisted with `iTCO_wdt` and `wdat_wdt`), stop timeout 1min 30s (10s, system and user
  managers), `NVreg_InitializeSystemMemoryAllocations` 1 (0). Already matching: `none` I/O scheduler on NVMe, the
  open-files limit (NixOS 524288). Not taken: the NVIDIA runtime power rule (for laptops), the journal and coredump
  caps, the audio rtprio limits (rtkit), `game-performance` (unused: no Steam launch option has it). Evaluated for
  both hosts; tick after each machine runs it: the sysctls read the new values, `zramctl` shows the size of RAM,
  `cat /sys/kernel/mm/transparent_hugepage/defrag` selects `defer+madvise`, `systemctl show -p DefaultTimeoutStopUSec`
  is 10s, and after a reboot `sp5100_tco` is not loaded and the desktop's `/proc/driver/nvidia/params` shows
  `InitializeSystemMemoryAllocations: 0`.
  Desktop verified 2026-12-21 after comin deployed #110 and a reboot: the six sysctls read 150, 0, 50, 10, 3 and 0,
  `zramctl` shows 30.5G (RAM 30Gi), THP defrag `[defer+madvise]`, `DefaultTimeoutStopUSec=10s` for system and user,
  no watchdog module loaded, `InitializeSystemMemoryAllocations: 0`. Workstation verified 2026-12-22 after comin deployed it, without a reboot: the sysctls and both timeouts were live; the owner applied the boot-time parts by hand (THP defrag written to sysfs, `modprobe -r wdat_wdt`, the zram units restarted), after which THP defrag reads `[defer+madvise]`, no watchdog module is loaded and `zramctl` shows 62.3G (RAM 62Gi).

## Parity check

Done on both machines before the dotfiles repository was retired, from its checkout (`scripts/home-parity.sh`, removed
since, see [home](home.md#parity-check)). It listed every file the repository manages
(`chezmoi managed --path-style=relative`; the list is not committed because it includes the
names of key files), built the flake's home-manager output, and compared the file lists and the
contents path by path. Every difference was either fixed or written down with the reason.
Files whose content is secret were compared by hash.

## How to pick this up

1. Read [AGENTS.md](../../AGENTS.md) (policy) and this page.
2. Confirm the status against reality before relying on it: the backup state on the NAS, the
   open pull requests, the machine's current state. Fix this page if it is wrong.
3. Take the first unticked item that is not blocked on the owner, do it in its own PR, and
   update this page and any other doc the change touches in the same PR.
4. Who runs `sudo`, NAS and disk steps is in [AGENTS.md](../../AGENTS.md#operational-safety). Hand over exact commands for the
   owner's.
