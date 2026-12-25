# Caddy with the layer4 module (https://github.com/mholt/caddy-l4), for public-edge (docs/servers/README.md). home-ops
# runs ghcr.io/bjw-s-labs/caddy-l4 there today, which builds caddy-l4 from its default branch; this pins a release.
# Caddy itself is nixpkgs' `caddy`, moved by lock file maintenance.
#
# To update: Renovate bumps `version` (github-tags, the regex manager in .renovaterc.json5). `hash` covers the vendored
# source of Caddy and the plugin, so it changes with either; the Flake check fills it in on the pull request
# (scripts/update-package-hashes.sh).
{ caddy }:

let
  # renovate: datasource=github-tags depName=mholt/caddy-l4
  version = "0.1.3";
in
caddy.withPlugins {
  plugins = [ "github.com/mholt/caddy-l4@v${version}" ];
  hash = "sha256-twZqaTXvLUkywYEut5nYvFM3zoXa8AotXltz+gUZV30=";
}
