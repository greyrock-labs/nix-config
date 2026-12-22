# netboot.xyz's UEFI boot file for firmware with its own network driver (SNP), the one Kea hands PXE clients on VLANs 10
# and 20 (`boot-file-name` `netboot.xyz-snponly.efi`, nixos/modules/dns/kea-base.json). The release build chains the
# menus from boot.netboot.xyz over HTTPS, so nothing else is served locally (docs/servers/README.md, "Decisions").
# nixpkgs' `netbootxyz-efi` is the release's `netboot.xyz.efi` (iPXE's own drivers), not this file. The output is a
# directory holding only the file, used as the TFTP root (nixos/modules/dns/netboot.nix).
#
# To update: Renovate bumps `version` (github-releases, the regex manager in .renovaterc.json5); put lib.fakeHash in
# `hash`, build (scripts/flake-build.sh builds every package), and copy the hash the error prints.
{
  lib,
  fetchurl,
  runCommand,
}:

let
  # renovate: datasource=github-releases depName=netbootxyz/netboot.xyz
  version = "3.0.3";
  efi = fetchurl {
    url = "https://github.com/netbootxyz/netboot.xyz/releases/download/${version}/netboot.xyz-snponly.efi";
    hash = "sha256-jMuMqez6oWkvqP9a+TlHRixm677xDrZKPw2/z+ydy0Y=";
  };
in
runCommand "netbootxyz-snponly-${version}"
  {
    inherit version;
    meta = {
      description = "netboot.xyz's SNP-only UEFI boot file, as a TFTP root";
      homepage = "https://netboot.xyz";
      license = lib.licenses.asl20;
      platforms = lib.platforms.all;
    };
  }
  ''
    install -Dm444 ${efi} $out/netboot.xyz-snponly.efi
  ''
