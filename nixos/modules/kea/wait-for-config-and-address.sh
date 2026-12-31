# Wait until Kea can start: its configuration is on disk and its address is on the interface. Called by
# kea-dhcp4-server.service (default.nix), whose start timeout ends the wait, and which systemd then starts again.
config="$1" interface="$2" address="$3"

ready() {
  [ -s "$config" ] || { missing="$config"; return 1; }
  found=$(ip -4 -o addr show dev "$interface" to "$address/32" 2>/dev/null) || found=""
  if [ -z "$found" ] || [[ "$found" == *tentative* ]]; then
    missing="$address on $interface"
    return 1
  fi
}

said=""
until ready; do
  if [ "$missing" != "$said" ]; then
    echo "waiting for $missing"
    said="$missing"
  fi
  sleep 2
done
