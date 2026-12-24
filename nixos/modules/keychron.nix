{ config, lib, ... }:
{
  config = lib.mkIf config.mySystem.traits.keychron {
    # udev rules that give the person logged in at the machine access to the keyboard's configuration interface
    # (hidraw, root-only by default). Keychron Launcher (https://launcher.keychron.com) configures the keyboard from
    # Chrome over WebHID; Firefox has no WebHID.
    hardware.keyboard.qmk = {
      enable = true;
      keychronSupport = true;
    };
  };
}
