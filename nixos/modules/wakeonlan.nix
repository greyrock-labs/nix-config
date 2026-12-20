{ config, lib, ... }:
{
  config = lib.mkIf config.mySystem.traits.wakeOnLan {
    # Wake on a magic packet (0x40) for every wired connection whose profile leaves wake-on-lan at "default", which
    # is NetworkManager's own default. NetworkManager sets it on the card each time the connection comes up; the
    # firmware's wake-on-LAN setting must be on too.
    networking.networkmanager.settings.connection."ethernet.wake-on-lan" = 64;
  };
}
