# Caddy with the Cloudflare DNS provider (https://github.com/caddy-dns/cloudflare), for the ACME DNS challenge on hosts
# that serve nothing publicly: the resolvers' Caddy listens on their tunnel address only (nixos/modules/resolver.nix),
# the dns hosts' on their first address at home (nixos/modules/dns/default.nix).
# Caddy itself is nixpkgs' `caddy`, moved by lock file maintenance.
#
# To update: Renovate bumps `version` (github-tags, the regex manager in .renovaterc.json5). `hash` covers the vendored
# source of Caddy and the plugin, so it changes with either; the Flake check fills it in on the pull request
# (scripts/update-package-hashes.sh).
{ caddy }:

let
  # renovate: datasource=github-tags depName=caddy-dns/cloudflare
  version = "0.2.4";
in
caddy.withPlugins {
  plugins = [ "github.com/caddy-dns/cloudflare@v${version}" ];
  hash = "sha256-rpvV/CHi6aqTqJbMtoSDuOUIENkhOdXwbOiXtOkJEmw=";
}
