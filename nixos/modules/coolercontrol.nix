{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.coolercontrol;
  server = config.mySystem.traits.server;
  seed = cfg.settingsDir;
  seedHash = builtins.hashString "sha256" (
    builtins.readFile (seed + "/config.toml")
    + builtins.readFile (seed + "/config-ui.json")
    + lib.optionalString hasOverrides (builtins.readFile (seed + "/overrides.toml"))
  );
  # The names given in the UI; a host that renamed nothing has no such file.
  hasOverrides = builtins.pathExists (seed + "/overrides.toml");
in
{
  # CoolerControl (trait `coolercontrol`). Each machine has its own fans, so its settings and its sensor driver are set
  # per host.
  options.mySystem.coolercontrol = {
    settingsDir = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      example = lib.literalExpression "./coolercontrol";
      description = ''
        This host's directory with the daemon's `config.toml`, `config-ui.json` and, if there is one, `overrides.toml`
        (names given in the UI). The daemon rewrites config.toml itself when a setting changes in the UI, so the files are
        seeded rather than linked: they are copied to
        /etc/coolercontrol again only when this repository's copy changes. To keep a change made in the UI, copy the
        files back into this directory. Null leaves /etc/coolercontrol alone.
      '';
    };
    it87.enable = lib.mkEnableOption "the it87 driver for boards whose fans are on an ITE Super I/O chip";
  };

  config = lib.mkIf config.mySystem.traits.coolercontrol (
    lib.mkMerge [
      { programs.coolercontrol.enable = !server; }

      # On a server only the daemon, with its web interface: programs.coolercontrol would add the desktop app.
      (lib.mkIf server {
        systemd.packages = [ pkgs.coolercontrol.coolercontrold ];
        systemd.services.coolercontrold = {
          wantedBy = [ "multi-user.target" ];
          environment.CC_SERVICE_DIR = "/run/systemd/system";
        };
      })

      # The BIOS claims the chip's ACPI resources (see acpi_enforce_resources in the host), so the driver is told to
      # ignore the conflict.
      (lib.mkIf cfg.it87.enable {
        boot.extraModulePackages = [ config.boot.kernelPackages.it87 ];
        boot.kernelModules = [ "it87" ];
        boot.extraModprobeConfig = "options it87 ignore_resource_conflict=1";
      })

      (lib.mkIf (cfg.settingsDir != null) {
        systemd.services.coolercontrold.preStart = ''
          marker=/var/lib/coolercontrol-seed
          if [ "$(cat "$marker" 2>/dev/null)" != "${seedHash}" ]; then
            install -D -m 644 ${seed}/config.toml /etc/coolercontrol/config.toml
            install -D -m 644 ${seed}/config-ui.json /etc/coolercontrol/config-ui.json${lib.optionalString hasOverrides "\ninstall -D -m 644 ${seed}/overrides.toml /etc/coolercontrol/overrides.toml"}
            echo "${seedHash}" >"$marker"
          fi
        '';
      })
    ]
  );
}
