{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mySystem.bmcFans;
  plugin = pkgs.callPackage ../../../pkgs/coolercontrol-custom-device/package.nix { };
  pluginId = "custom-device";
  pluginDir = "/var/lib/coolercontrol/plugins/${pluginId}";

  # Kept close to the script the NAS had under TrueNAS (home-ops history, docker/nas/05-coolercontrol/fan), whose
  # comments say why it caches and locks.
  fan = pkgs.writeShellApplication {
    name = "fan";
    runtimeInputs = with pkgs; [
      coreutils
      gawk
      ipmitool
    ];
    # As the original: without pipefail, because awk stops reading early.
    bashOptions = [
      "errexit"
      "nounset"
    ];
    # It relies on word splitting.
    excludeShellChecks = [
      "SC2013"
      "SC2015"
      "SC2046"
      "SC2086"
      "SC2154"
      "SC2329"
    ];
    text = builtins.readFile ./fan.sh;
  };

  # `id` and `label` name the device and its channels in config.toml: a new id is a new device, without its profile.
  pluginConfig = (pkgs.formats.json { }).generate "custom-device.json" {
    devices = [
      {
        id = "bmc";
        label = "BMC Fans";
        channels = lib.mapAttrsToList (
          n: label:
          let
            command = args: "${lib.getExe fan} ${args}";
          in
          {
            id = "fan${n}";
            inherit label;
            commands = {
              get_rpm = command "rpm ${n}";
              get_duty = command "duty ${n}";
              set_duty = command "set ${n} {duty}";
              # When the plugin stops.
              reset = command "set ${n} 50";
            };
          }
        ) cfg.fans;
        temps = [ ];
      }
    ];
  };
in
{
  # The fans of an ASRock Rack X570D4U-2L2T, which only its BMC can set, as a device in CoolerControl (trait `bmcFans`): the
  # Custom Device plugin runs ./fan.sh, which talks to the BMC over IPMI. Every fan has to be in Manual mode in the BMC.
  options.mySystem.traits.bmcFans = lib.mkEnableOption "CoolerControl setting the fans through the ASRock Rack BMC";

  options.mySystem.bmcFans.fans = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    default = { };
    example = {
      "1" = "Chassis FAN1";
    };
    description = "The connected fans: the number on the board, with the name CoolerControl shows.";
  };

  config = lib.mkIf config.mySystem.traits.bmcFans {
    assertions = [
      {
        assertion = config.mySystem.traits.coolercontrol;
        message = "mySystem.traits.bmcFans needs mySystem.traits.coolercontrol.";
      }
    ];

    # /dev/ipmi0
    boot.kernelModules = [
      "ipmi_si"
      "ipmi_devintf"
    ];
    environment.systemPackages = [
      fan
      pkgs.ipmitool
    ];

    # The daemon wants a directory it can write, so the plugin is copied there at every start; a change made to the
    # plugin's own settings in the UI lasts until then.
    systemd.services.coolercontrold.preStart = ''
      install -d -m 755 ${pluginDir}/ui
      sed -e 's|^executable = .*|executable = "${lib.getExe plugin}"|' -e 's|^privileged = .*|privileged = true|' \
        ${plugin}/share/custom-device/manifest.toml >${pluginDir}/manifest.toml
      install -m 644 ${plugin}/share/custom-device/ui/index.html ${pluginDir}/ui/index.html
      install -m 600 ${pluginConfig} ${pluginDir}/config.json
    '';

    # The daemon writes this unit to /run/systemd/system itself; this only adds what it lacks here.
    systemd.services."cc-plugin-${pluginId}" = {
      overrideStrategy = "asDropin";
      path = [ pkgs.bash ];
      serviceConfig.RuntimeDirectory = "bmc-fans";
    };
  };
}
