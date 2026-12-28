# Discord Phoenix, Discord's Rust client: nixpkgs' recipe (`recipe`, passed in flake.nix) with the version set here. A build
# stops working about two weeks after it was made ("This build has expired") and cannot update itself in the Nix store, and
# nixpkgs moves here only with the reviewed lock file updates (docs/dependencies.md, "Discord Phoenix").
#
# To update: nothing by hand. Renovate changes `tag` and `sha256` together from Discord's own version feed (the custom
# datasource discord-phoenix and the `tag`/`sha256` regex manager in .renovaterc.json5).
{ fetchurl, recipe }:

let
  # renovate: datasource=custom.discord-phoenix depName=discord-phoenix
  tag = "2.0.102204";
  sha256 = "5c07dec9a82f8b5510b1d90e95fb71ce053b2c0067a0a7b23f3b4768f601a46b";
in
recipe.overrideAttrs {
  version = tag;
  src = fetchurl {
    # With the version in the name, a new version with the old hash is downloaded and refused, not taken from the store.
    name = "discord-phoenix-stable-${tag}-x86_64-linux.distro";
    url = "https://stable.dl2.discordapp.net/distro/phoenix/stable/linux/x64/${tag}/full.distro";
    inherit sha256;
  };
}
