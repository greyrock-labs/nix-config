{ pkgs, inputs, ... }:
{
  # Applications of every desktop user. Todd's own are in packages.nix; system utilities are in nixos/modules/packages.nix.
  # docs/migration/packages.md says where every package on the old install went.
  home.packages =
    with pkgs;
    [
      # Desktop applications
      # Not in nixpkgs: pkgs/claude-desktop, kept current by .forgejo/workflows/update-claude-desktop.yaml
      inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.claude-desktop
      chatgpt
      discord
      google-chrome
      ffmpegthumbnailer
      haruna
      nextcloud-client
      onlyoffice-desktopeditors
      pavucontrol
      signal-desktop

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
    ]
    # gst-vaapi was folded into gst-plugins-bad in GStreamer 1.28
    ++ (with gst_all_1; [
      gst-libav
      gst-plugins-bad
      gst-plugins-base
      gst-plugins-good
      gst-plugins-rs
      gst-plugins-ugly
    ]);

  programs.firefox.enable = true;
}
