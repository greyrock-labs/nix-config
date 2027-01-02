# Give this host the shared DNS address while dnsdist, BIND, Blocky and Knot answer (announce.nix).
# dns-shared-address <address> <metrics file> <name that Blocky blocks> <1, or 0 to only look>
# Every question is answered by this host alone: were one to need the internet, the VPSs, the cluster or the router, all
# nodes would withdraw at once when that is away, and take the house's own names with them.
address="$1" metrics="$2" blocked="$3" wanted="$4" link=dns-shared

ask() { dig +time=1 +tries=1 +noall +comments +answer "$@" 2>/dev/null || true; }
# These two through dnsdist.
bind() { [[ $(ask @127.0.0.1 bind-check.internal.greyrock.io) == *192.0.2.56* ]]; }
blocky() { [[ $(ask @127.0.0.1 "$blocked") == *"status: NXDOMAIN"* ]]; }
# Its address for the blocked name shows that the NXDOMAIN above is Blocky's.
knot() {
  [[ $(ask @127.0.0.1 -p 5302 knot-check.internal.greyrock.io) == *192.0.2.54* ]] &&
    [[ $(ask @127.0.0.1 -p 5302 "$blocked") == *192.0.2.57* ]]
}

if [ "$wanted" = 1 ]; then
  ip link show "$link" >/dev/null 2>&1 || ip link add "$link" type dummy
  ip address flush dev "$link"
  ip link set "$link" up
fi

announced=0 good=0 bad=0
while true; do
  ok=1 lines=
  for part in bind blocky knot; do
    if "$part"; then
      result=1
    else
      result=0 ok=0
    fi
    lines+="dns_shared_address_check{part=\"$part\"} $result"$'\n'
  done

  if [ "$announced" = 1 ]; then
    if [ "$ok" = 1 ]; then bad=0; else bad=$((bad + 1)); fi
    if [ "$bad" -ge 3 ]; then
      echo "withdrawing $address: $(grep -v ' 1$' <<<"$lines" | paste -sd' ')"
      ip address delete "$address/32" dev "$link"
      announced=0 good=0
    fi
  elif [ "$wanted" = 1 ]; then
    if [ "$ok" = 1 ]; then good=$((good + 1)); else good=0; fi
    if [ "$good" -ge 3 ]; then
      echo "announcing $address"
      ip address add "$address/32" dev "$link"
      announced=1 bad=0
    fi
  fi

  cat >"$metrics.tmp" <<END
# HELP dns_shared_address_wanted Whether this node is meant to have the shared DNS address (1) or not (0).
# TYPE dns_shared_address_wanted gauge
dns_shared_address_wanted $wanted
# HELP dns_shared_address_announced Whether this node has the shared DNS address (1) or not (0).
# TYPE dns_shared_address_announced gauge
dns_shared_address_announced $announced
# HELP dns_shared_address_check Whether a part of this node answered the last check (1) or not (0).
# TYPE dns_shared_address_check gauge
$lines
END
  mv "$metrics.tmp" "$metrics"
  sleep 2
done
