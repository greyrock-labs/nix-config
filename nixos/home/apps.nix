{ pkgs, inputs, ... }:
let
  # "Connect to cloud" -> Nextcloud goes straight to our server instead of asking for an address, and the login opens
  # at the start of the program while the user is not signed in (files/onlyoffice-login.js). The program has no setting for either: `entryPage` is the field its Box and Dropbox entries use, in a file inside the package.
  onlyoffice = pkgs.onlyoffice-desktopeditors.override (prev: {
    stdenv = prev.stdenv // {
      mkDerivation =
        args:
        (prev.stdenv.mkDerivation args).overrideAttrs (old: {
          postInstall = (old.postInstall or "") + ''
            config=$out/share/desktopeditors/providers/nextcloud/config.json
            ${pkgs.jq}/bin/jq -e 'select(.provider == "nextcloud") | .entryPage = "https://files.greyrock.io"' \
              "$config" > config.json
            mv config.json "$config"

            page=$out/share/desktopeditors/index.html
            [ "$(grep -c '^  </body>$' "$page")" = 1 ]
            { echo '<script>'; cat ${./files/onlyoffice-login.js}; echo '</script>'; } > login.html
            sed -i -e '/^  <\/body>$/{' -e 'r login.html' -e 'N' -e '}' "$page"
          '';
        });
    };
  });
in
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
      onlyoffice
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
