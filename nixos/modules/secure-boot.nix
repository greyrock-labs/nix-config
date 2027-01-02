{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.boot;
in
{
  options.mySystem.boot.secureBoot.enable =
    lib.mkEnableOption "Secure Boot, signed with the owner's keys in /var/lib/sbctl";

  # The keys are created once on the machine (`sbctl create-keys`) before the first rebuild with this on, and never leave
  # it; enrolling them is in docs/migration/secure-boot.md.
  config = lib.mkIf (cfg.enable && cfg.secureBoot.enable) (
    lib.mkMerge [
      { environment.systemPackages = [ pkgs.sbctl ]; }

      # systemd-boot, which nixpkgs cannot sign. lanzaboote signs it and one image for each generation. It writes a signed file
      # beside the old one and only then replaces it, so a deployment that cannot sign leaves the machine as it was.
      (lib.mkIf (!cfg.limine.enable) {
        boot.lanzaboote = {
          enable = true;
          pkiBundle = "/var/lib/sbctl";
          configurationLimit = 10;
        };
      })

      (lib.mkIf cfg.limine.enable {
        # Only Limine itself is signed. It carries the checksum of its configuration, which has those of the kernels and
        # initrds, and stops when one does not match.
        boot.loader.limine.secureBoot.enable = true;
        # The installer replaces Limine first and ignores a failed signature, which leaves one that the firmware refuses at the
        # next boot. So a deployment signs a copy before anything is changed, and fails when that does not work.
        system.preSwitchChecks.secureBootSigning = ''
          keys=/var/lib/sbctl/keys/db
          # Without any keys the installer stops by itself before it changes anything.
          [ -d "$keys" ] || exit 0
          case "''${2-}" in
            switch | boot)
              tmp=$(${lib.getExe' pkgs.coreutils "mktemp"} -d)
              trap '${lib.getExe' pkgs.coreutils "rm"} -rf "$tmp"' EXIT
              ${lib.getExe' pkgs.sbsigntool "sbsign"} --key "$keys/db.key" --cert "$keys/db.pem" --output "$tmp/limine.efi" \
                ${config.boot.loader.limine.package}/share/limine/BOOTX64.EFI
              ;;
          esac
        '';
        # And afterwards that the installed one has the signature.
        boot.loader.limine.extraInstallCommands = ''
          ${lib.getExe' pkgs.sbsigntool "sbverify"} --cert /var/lib/sbctl/keys/db/db.pem \
            ${config.boot.loader.efi.efiSysMountPoint}/efi/limine/BOOTX64.EFI
        '';
      })
    ]
  );
}
