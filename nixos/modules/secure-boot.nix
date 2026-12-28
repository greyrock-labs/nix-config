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
  config = lib.mkIf (cfg.enable && cfg.secureBoot.enable) {
    environment.systemPackages = [ pkgs.sbctl ];
    # Only Limine itself is signed. It carries the checksum of its configuration, which has those of the kernels and
    # initrds, and stops when one does not match.
    boot.loader.limine.secureBoot.enable = true;
  };
}
