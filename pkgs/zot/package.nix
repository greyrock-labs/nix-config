# zot (https://zotregistry.dev), the container registry registry.greyrock.io, for the NAS (docs/servers/nas.md, "zot").
# Not in nixpkgs, and its repository has no Nix package. This is the release's own binary, the full build with every
# extension: one hash, which Renovate can update, where a build from source needs three filled in by hand (source, Go
# modules, web interface).
#
# To update: nothing by hand. Renovate changes `tag` and `sha256` together (github-release-attachments, its own regex
# manager in .renovaterc.json5, which needs the tag as GitHub has it and the hash in hex, as in the release's
# checksums.sha256.txt).
{
  lib,
  stdenvNoCC,
  fetchurl,
  patchelf,
  stdenv,
}:

let
  # renovate: datasource=github-release-attachments depName=project-zot/zot
  tag = "v2.1.24";
  sha256 = "7492e83683ed74ec5ca1b62217a96d0f1ed281b78d13249fabffed4d4dabb1fa";
in
stdenvNoCC.mkDerivation {
  pname = "zot";
  version = lib.removePrefix "v" tag;

  src = fetchurl {
    # With the tag in the name, a new tag with the old hash is downloaded and refused, not taken from the store.
    name = "zot-linux-amd64-${tag}";
    url = "https://github.com/project-zot/zot/releases/download/${tag}/zot-linux-amd64";
    inherit sha256;
  };

  dontUnpack = true;
  dontStrip = true;
  nativeBuildInputs = [ patchelf ];

  # Built without cgo, so it links no library, but as a position-independent executable it names the loader in /lib64.
  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/zot
    patchelf --set-interpreter ${stdenv.cc.bintools.dynamicLinker} $out/bin/zot
    runHook postInstall
  '';

  # Stop an update that lost an extension the NAS uses: zot itself only logs a warning and serves without it.
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    $out/bin/zot --version 2>&1 | tee version.log
    grep -qF '"commit":"${tag}-' version.log
    for extension in search sync ui mgmt userprefs; do
      grep -qE "\"binary-type\":\"[a-z-]*-$extension[-\"]" version.log
    done
    runHook postInstallCheck
  '';

  meta = {
    description = "OCI-native container image registry";
    homepage = "https://zotregistry.dev";
    license = lib.licenses.asl20;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "zot";
  };
}
