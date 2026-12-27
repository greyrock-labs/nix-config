{ pkgs, ... }:
let
  # The weather widget the dotfiles fetched as an archive (.chezmoiexternal.toml). Pinned by version and hash; a new
  # release means a new version and hash here (docs/migration/home.md#plasma-weather-widget).
  version = "3.8.6";
  wunderground =
    pkgs.runCommand "plasmoid-wunderground-${version}" { nativeBuildInputs = [ pkgs.unzip ]; }
      ''
        mkdir -p $out
        unzip -q ${
          pkgs.fetchurl {
            url = "https://github.com/k-donn/plasmoid-wunderground/releases/download/v${version}/plasmoid-wunderground-v${version}-plasma6_0.plasmoid";
            hash = "sha256-7rJwvyw+4jZ0KtcazF5e58qkEvUS4mkAUk4h8wRRUFA=";
          }
        } -d $out
      '';
in
{
  # No theme, colour scheme, cursor or wallpaper here: those are chosen in System Settings. plasma-manager stays enabled for
  # the session setting in desktop.nix.
  programs.plasma.enable = true;

  xdg.dataFile."plasma/plasmoids/com.github.k-donn.plasmoid-wunderground".source = wunderground;
}
