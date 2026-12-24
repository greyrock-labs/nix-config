# CoolerControl's Custom Device plugin (https://gitlab.com/coolercontrol/cc-plugin-custom-device), which reads and sets fans
# with shell commands, for the NAS's fans on the BMC (nixos/modules/nas/fans.nix). Not in nixpkgs.
#
# To update: Renovate bumps `version` (gitlab-tags, the regex manager in .renovaterc.json5); the build then stops at a hash
# mismatch, first of `hash` (the source), then of `cargoHash`: put the hash after `got` in each.
{
  lib,
  rustPlatform,
  fetchFromGitLab,
  protobuf,
}:

rustPlatform.buildRustPackage rec {
  pname = "coolercontrol-custom-device";
  # renovate: datasource=gitlab-tags depName=coolercontrol/cc-plugin-custom-device
  version = "0.2.1";

  src = fetchFromGitLab {
    owner = "coolercontrol";
    repo = "cc-plugin-custom-device";
    tag = version;
    hash = "sha256-TGQfzyHqXJyEBhvRSmrblWoBwWSxRDi7gq0/e1t5FAQ=";
  };
  cargoHash = "sha256-5kWzxQMxRjb3TuUXSJWTG6JFv/rp4+8z2PFwQnW8Esg=";

  nativeBuildInputs = [ protobuf ];

  # The plugin directory as the daemon wants it, without the config.json.
  postInstall = ''
    install -Dm644 -t $out/share/custom-device plugin-files/manifest.toml
    install -Dm644 -t $out/share/custom-device/ui plugin-files/ui/index.html
  '';

  meta = {
    description = "CoolerControl plugin for devices driven by shell commands";
    homepage = "https://gitlab.com/coolercontrol/cc-plugin-custom-device";
    license = lib.licenses.gpl3Plus;
    platforms = [ "x86_64-linux" ];
    mainProgram = "custom-device";
  };
}
