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
  # Only what the old install set explicitly: the colour scheme and the cursor. The rest of the Plasma configuration
  # (panels, shortcuts, power and input settings) comes back from the home archive, see
  # docs/migration/backup-and-restore.md.
  programs.plasma = {
    enable = true;
    workspace = {
      colorScheme = "CatppuccinMochaMauve";
      cursor.theme = "catppuccin-mocha-rosewater-cursors";
    };
  };

  xdg.dataFile."plasma/plasmoids/com.github.k-donn.plasmoid-wunderground".source = wunderground;
}
