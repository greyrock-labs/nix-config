{
  config,
  lib,
  pkgs,
  ...
}:
{
  # Use the NTP servers from the DHCP lease instead of the default pool. NetworkManager does not hand them to
  # systemd-timesyncd, so a dispatcher writes them to a runtime drop-in per interface; the empty NTP= resets
  # the configured servers. Without a lease NTP option the drop-in is removed and the defaults apply again.
  # Desktops only (NetworkManager); on servers systemd-networkd hands the lease's NTP servers to timesyncd itself.
  config = lib.mkIf config.mySystem.traits.desktop {
    networking.networkmanager.dispatcherScripts = [
      {
        type = "basic";
        source = pkgs.writeShellScript "20-timesyncd-dhcp" ''
          case "$2" in
            up|dhcp4-change|down) ;;
            *) exit 0 ;;
          esac
          dropin="/run/systemd/timesyncd.conf.d/50-nm-$1.conf"
          if [ "$2" != down ] && [ -n "$DHCP4_NTP_SERVERS" ]; then
            mkdir -p /run/systemd/timesyncd.conf.d
            printf '[Time]\nNTP=\nNTP=%s\n' "$DHCP4_NTP_SERVERS" >"$dropin"
          else
            rm -f "$dropin"
          fi
          ${config.systemd.package}/bin/systemctl try-restart systemd-timesyncd.service
        '';
      }
    ];
  };
}
