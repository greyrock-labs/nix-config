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

      # lanzaboote replaces the systemd-boot module: it installs systemd-boot itself and signs it and every generation's
      # unified kernel image. systemd-boot options other than the loader settings do not apply under it.
      (lib.mkIf (cfg.loader == "systemd-boot") {
        boot.loader.systemd-boot.enable = lib.mkForce false;
        boot.lanzaboote = {
          enable = true;
          pkiBundle = "/var/lib/sbctl";
          # comin adds a generation to the system profile for every deployment (nixos/modules/comin.nix); without a
          # limit their signed images would fill the 4G ESP.
          configurationLimit = 10;
        };
      })

      # Only Limine itself is signed. It carries the checksum of its configuration, which has those of the kernels and
      # initrds, and stops when one does not match.
      (lib.mkIf (cfg.loader == "limine") {
        boot.loader.limine.secureBoot.enable = true;
        # Signs fwupd's EFI program into /run/fwupd-efi, which tmpfiles makes at boot. On the switch from lanzaboote its unit of
        # the same name takes that directory away when it stops, and this one then failed, and the deployment with it.
        systemd.services.fwupd-efi = lib.mkIf config.services.fwupd.enable {
          serviceConfig.ExecStartPre = "${config.systemd.package}/bin/systemd-tmpfiles --create --prefix=/run/fwupd-efi";
        };
      })
    ]
  );
}
