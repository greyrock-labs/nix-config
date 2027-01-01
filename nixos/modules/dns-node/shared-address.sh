# Give this host the shared DNS address while dnsdist, BIND, Blocky and Knot answer (announce.nix).
# dns-shared-address <address> <metrics file>
# Every question is answered by this host alone: were one to need the internet, the VPSs or the cluster, all nodes would
# withdraw at once when that is away, and take the house's own names with them.
address="$1" metrics="$2" link=dns-shared

ask() { dig +time=1 +tries=1 +noall +comments +answer "$@" 2>/dev/null || true; }
# dnsdist and BIND. "answer" alone: NOERROR with nothing in it is not one.
bind() { [[ $(ask @127.0.0.1 internal.greyrock.io SOA) == *"SOA"*dhcp-01.* ]]; }
blocky() { [[ $(ask @127.0.0.1 -p 5303 blocky-check.internal.greyrock.io) == *192.0.2.55* ]]; }
knot() { [[ $(ask @127.0.0.1 -p 5302 knot-check.internal.greyrock.io) == *192.0.2.54* ]]; }
# Only to begin: without this zone the node would answer bao.greyrock.io with SERVFAIL. It is no reason to stop, since it ends
# on all nodes at once when the cluster has been away for four weeks.
greyrock() { [[ $(ask @127.0.0.1 -p 5301 greyrock.io SOA) == *flags:*" aa"*"ANSWER: 1"* ]]; }

ip link show "$link" >/dev/null 2>&1 || ip link add "$link" type dummy
ip address flush dev "$link"
ip link set "$link" up

announced=0 good=0 bad=0
while true; do
  ok=1 begin=1 lines=
  for part in bind blocky knot greyrock; do
    if "$part"; then
      result=1
    else
      result=0 begin=0
      [ "$part" = greyrock ] || ok=0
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
  else
    if [ "$begin" = 1 ]; then good=$((good + 1)); else good=0; fi
    if [ "$good" -ge 3 ]; then
      echo "announcing $address"
      ip address add "$address/32" dev "$link"
      announced=1 bad=0
    fi
  fi

  cat >"$metrics.tmp" <<END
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
