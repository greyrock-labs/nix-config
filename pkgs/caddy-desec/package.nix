# Caddy with the deSEC DNS provider (https://github.com/caddy-dns/desec), for the ACME DNS challenge on hosts
# that serve nothing publicly: the resolvers' Caddy listens on their tunnel address only (nixos/modules/resolver.nix),
# the dns hosts' on their first address at home (nixos/modules/dns/default.nix).
# Caddy itself is nixpkgs' `caddy`, moved by lock file maintenance.
#
# To update: Renovate bumps `version` (github-tags, the regex manager in .renovaterc.json5). `hash` covers the vendored
# source of Caddy and the plugin, so it changes with either; the Flake check fills it in on the pull request
# (scripts/update-package-hashes.sh).
{ caddy }:

let
  # renovate: datasource=github-tags depName=caddy-dns/desec
  version = "1.1.1";
in
caddy.withPlugins {
  plugins = [ "github.com/caddy-dns/desec@v${version}" ];
  hash = "sha256-KoQiw2BhmHDK9yWBLcJNaYsiYj3EEpb2iQaDNSzoiRo=";
}
