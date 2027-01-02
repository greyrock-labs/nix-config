# Metrics of a DNS node that take longer to get, or need the internet (probes.nix).
# dns-probes <metrics file> <name that Blocky blocks> <public name> <BGP neighbors, or nothing> <copied zone>...
metrics="$1" blocked="$2" public="$3" neighbors="$4"
shift 4
trap 'rm -f "$metrics.tmp"' EXIT

# As a filtered client, which is everyone but the guests, with an address by which query-log.nix knows it. Not through dnsdist, which replaces the subnet with that of who asks.
ask() { dig @127.0.0.1 -p 5303 +subnet=192.0.2.53/32 +time=7 +tries=1 +noall +comments +answer "$1" A 2>/dev/null || true; }
probe() { echo "dns_filter_probe_success{probe=\"$1\"} $2"; }

{
  echo '# HELP dns_filter_probe_success Whether Blocky blocks the name it has to (blocked) and resolves a public one (public).'
  echo '# TYPE dns_filter_probe_success gauge'
  if grep -q 'status: NXDOMAIN' <<<"$(ask "$blocked")"; then probe blocked 1; else probe blocked 0; fi
  if grep -qE '[[:space:]]A[[:space:]]+[0-9.]+$' <<<"$(ask "$public")"; then probe public 1; else probe public 0; fi

  echo '# HELP dns_zone_expiry_timestamp_seconds When a copied zone stops being answered unless the router is back; 0 when it is not there.'
  echo '# TYPE dns_zone_expiry_timestamp_seconds gauge'
  for zone in "$@"; do
    expires=$(rndc -t 3 zonestatus "$zone" 2>/dev/null | sed -n 's/^expires: //p') || true
    seconds=0
    [ -z "$expires" ] || seconds=$(date -d "$expires" +%s) || seconds=0
    echo "dns_zone_expiry_timestamp_seconds{zone=\"$zone\"} $seconds"
  done

  if [ -n "$neighbors" ]; then
    echo '# HELP dns_bgp_established Whether the BGP session with a neighbor stands (1) or not (0).'
    echo '# TYPE dns_bgp_established gauge'
    summary=$(vtysh -c 'show bgp ipv4 unicast summary json') || summary=
    # Each one always has a value, also when FRR does not know it or does not answer.
    for neighbor in $neighbors; do
      state=$(jq -r --arg neighbor "$neighbor" '.peers[$neighbor].state // ""' <<<"$summary") || state=
      if [ "$state" = Established ]; then up=1; else up=0; fi
      echo "dns_bgp_established{neighbor=\"$neighbor\"} $up"
    done
  fi
} >"$metrics.tmp"
mv "$metrics.tmp" "$metrics"
