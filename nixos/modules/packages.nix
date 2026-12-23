{
  config,
  lib,
  pkgs,
  ...
}:
{
  # System-wide tools: disk, network and hardware utilities, and the compression and shell basics the CachyOS install
  # had. Applications and development tools are in nixos/home/packages.nix. Where a package became an option (Bluetooth,
  # PipeWire, the firewall, Plasma's own parts) it is in nixos/modules/services.nix, not here. See
  # docs/migration/packages.md for where every old package went.
  # Desktops only; servers have their own short list (nixos/modules/server.nix).
  config = lib.mkIf config.mySystem.traits.desktop {
    environment.systemPackages = with pkgs; [
      alsa-utils
      arp-scan
      bind
      btop
      cryptsetup
      curl
      diffutils
      dmidecode
      dosfstools
      duf
      e2fsprogs
      efibootmgr
      efitools
      ethtool
      exfatprogs
      f2fs-tools
      fastfetch
      ffmpeg
      fsarchiver
      glances
      hdparm
      hwinfo
      inetutils
      jfsutils
      jq
      less
      lsscsi
      lvm2
      mdadm
      micro
      mtools
      nano
      nilfs-utils
      nfs-utils
      openssl
      perl
      picocom
      pv
      ripgrep
      rsync
      sbctl
      sg3_utils
      smartmontools
      sysfsutils
      tmux
      unrar
      unzip
      usbutils
      vim
      wget
      wl-clipboard
      xfsprogs
      mailutils # s-nail
      man-pages
      mesa-demos
      python3
      texinfo
    ];

    # mise downloads prebuilt tools (claude-sync, fjo, node and others) built for generic Linux; nix-ld lets them start.
    # Without it the workstation, which lacks the gaming trait, refused them ("Could not start dynamically linked
    # executable", 2026-12-21). nix-ld's base libraries come with it; the gaming trait adds the ones Wine needs.
    programs.nix-ld.enable = true;

    fonts.packages = with pkgs; [
      cantarell-fonts
      dejavu_fonts
      font-awesome
      ttf-bitstream-vera
      liberation_ttf
      monaspace
      nerd-fonts.meslo-lg
      noto-fonts
      noto-fonts-cjk-sans
      noto-fonts-color-emoji
      open-sans
    ];
  };
}
