# Wait until Kea can start: its configuration is on disk, and its interfaces exist, since it refuses a name it does not
# know. Their addresses may come later (kea-config.nix). Called by kea-dhcp4-server.service (kea.nix), whose start timeout
# ends the wait, and which systemd then starts again.
# kea-wait <configuration> <interface>...
config="$1"
shift

ready() {
  [ -s "$config" ] || { missing="$config"; return 1; }
  for interface in "$@"; do
    [ -e "/sys/class/net/$interface" ] || { missing="$interface"; return 1; }
  done
}

said=""
until ready "$@"; do
  if [ "$missing" != "$said" ]; then
    echo "waiting for $missing"
    said="$missing"
  fi
  sleep 1
done
