{ config, lib, ... }:
let
  cfg = config.mySystem.traits;
  # The daemon rewrites config.toml itself when a setting changes in the UI, so the files below are seeded
  # rather than linked: they are copied again only when this repository's copy changes. To keep a change made
  # in the UI, copy /etc/coolercontrol/config.toml (and config-ui.json) back into ../hosts/todds-desktop/coolercontrol.
  seed = ../hosts/todds-desktop/coolercontrol;
  seedHash = builtins.hashString "sha256" (
    builtins.readFile (seed + "/config.toml") + builtins.readFile (seed + "/config-ui.json")
  );
in
{
  config = lib.mkIf cfg.coolercontrol {
    programs.coolercontrol.enable = true;

    # The ITE Super I/O chip is claimed by the BIOS ACPI resources (see acpi_enforce_resources in the host), so
    # the driver is told to ignore the conflict.
    boot.extraModulePackages = [ config.boot.kernelPackages.it87 ];
    boot.kernelModules = [ "it87" ];
    boot.extraModprobeConfig = "options it87 ignore_resource_conflict=1";

    systemd.services.coolercontrold.preStart = ''
      marker=/var/lib/coolercontrol-seed
      if [ "$(cat "$marker" 2>/dev/null)" != "${seedHash}" ]; then
        install -D -m 644 ${seed}/config.toml /etc/coolercontrol/config.toml
        install -D -m 644 ${seed}/config-ui.json /etc/coolercontrol/config-ui.json
        echo "${seedHash}" >"$marker"
      fi
    '';
  };
}
