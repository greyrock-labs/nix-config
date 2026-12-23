{ pkgs, inputs, ... }:
{
  # Applications and development tools of the user environment. System utilities are in nixos/modules/packages.nix;
  # the shell and terminal tools are in shell.nix, VS Code in vscode.nix, the gaming stack in the gaming trait.
  # docs/migration/packages.md says where every package on the old install went.
  home.packages =
    with pkgs;
    [
      # Desktop applications
      alacritty
      # Not in nixpkgs: pkgs/claude-desktop, kept current by .forgejo/workflows/update-claude-desktop.yaml
      inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.claude-desktop
      bambu-studio
      bcompare
      chatgpt
      discord
      google-chrome
      ffmpegthumbnailer
      haruna
      lmstudio
      meld
      nextcloud-client
      onlyoffice-desktopeditors
      pavucontrol
      fluxer-bin
      signal-desktop
      winbox
      xsettingsd

      # Development and operations
      ansible
      cilium-cli
      # From sadjow/claude-code-nix (flake input claude-code), which ships Anthropic's releases sooner than nixpkgs
      inputs.claude-code.packages.${pkgs.stdenv.hostPlatform.system}.claude-code
      crun
      docker-compose
      doctl
      doggo
      fzf
      garage_2
      git
      google-cloud-sdk
      gum
      helm
      just
      lazygit
      libsecret
      kustomize
      kubectl
      mise
      openbao
      shellcheck
      stern
      yq-go

      # Plasma applications
      kdePackages.ark
      kdePackages.dolphin
      kdePackages.ffmpegthumbs
      kdePackages.filelight
      kdePackages.gwenview
      kdePackages.kate
      kdePackages.kcalc
      kdePackages.kdialog
      kdePackages.kdegraphics-thumbnailers
      kdePackages.kio-admin
      kdePackages.konsole
      kdePackages.kwalletmanager
      kdePackages.partitionmanager
      kdePackages.plasma-firewall
      kdePackages.skanpage
      kdePackages.spectacle
      vlc
      tesseract
      poppler

      # Theme: Catppuccin Mocha with the Mauve accent
      catppuccin-cursors.mochaRosewater
      catppuccin-gtk
      (catppuccin-kde.override {
        flavour = [ "mocha" ];
        accents = [ "mauve" ];
      })
      catppuccin-kvantum
      papirus-folders
    ]
    # gst-vaapi was folded into gst-plugins-bad in GStreamer 1.28
    ++ (with gst_all_1; [
      gst-libav
      gst-plugins-bad
      gst-plugins-base
      gst-plugins-good
      gst-plugins-rs
      gst-plugins-ugly
    ])
    ++ [ pkgs.nvidia-vaapi-driver ];

  programs.firefox.enable = true;
}
