# garage-ui (https://github.com/Noooste/garage-ui), Garage's web interface, for the NAS (docs/servers/nas.md,
# "garage-ui"). Not in nixpkgs. The release's own nix/package.nix builds it, with the nixpkgs given here; it is not a
# flake input because Renovate does not move an input pinned to a tag (docs/dependencies.md).
#
# To update: Renovate bumps `version` (github-tags, the regex manager in .renovaterc.json5); evaluation then stops with
# a NAR hash mismatch, and the hash after `got` goes in `sha256`. The Go and npm hashes are in the release.
{ callPackage }:

let
  # renovate: datasource=github-tags depName=Noooste/garage-ui
  version = "0.15.1";
  src = fetchTarball {
    url = "https://github.com/Noooste/garage-ui/archive/refs/tags/v${version}.tar.gz";
    sha256 = "sha256-0HMoBEw2FZykAJNa4P0e2VJ0kjXvp6RPx0ptFy4Nc94=";
  };
in
callPackage "${src}/nix/package.nix" { }
