{ pkgs, ... }:
{
  # System-wide tools: disk, network and hardware utilities, and the compression and shell basics the CachyOS install
  # had. Applications and development tools are in nixos/home/packages.nix. Where a package became an option (Bluetooth,
  # PipeWire, the firewall, Plasma's own parts) it is in nixos/modules/services.nix, not here. See
  # docs/migration/packages.md for where every old package went.
  environment.systemPackages = with pkgs; [
    alsa-utils
    arp-scan
    bind
    btop
    btrfs-progs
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
}
