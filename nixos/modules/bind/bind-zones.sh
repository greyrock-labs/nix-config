# See that the primary has its zones before BIND starts (default.nix). A primary that lost them must not start empty: its
# secondaries would ignore it or copy the empty zones. It fetches them back, serials and DHCID records included.
# bind-zones <directory> <key directory> <port> [<zone> <seed file>|-]... -- [<address>=<key name>]...
# Only a zone with a seed file may start empty.
dir="$1" keys="$2" port="$3"
shift 3
missing=() seeded=
while [ "$1" != -- ]; do
  zone="$1" seed="$2"
  shift 2
  if [ -s "$dir/$zone.zone" ]; then
    # BIND would start with a damaged file or journal (-j) too, and answer SERVFAIL.
    named-checkzone -q -j "$zone" "$dir/$zone.zone" && continue
    echo "$zone: the file or its journal is damaged"
    missing+=("$zone")
  elif [ "$seed" != - ]; then
    echo "$zone: new, starting empty"
    # BIND would play the old journal into the new zone, or refuse it.
    rm -f "${dir:?}/${zone:?}.zone.jnl"
    install -m 0640 "$seed" "$dir/$zone.zone"
    seeded=1
  else
    missing+=("$zone")
  fi
done
shift
# On the disk before BIND starts: after a power cut within the next seconds the files would be empty.
[ -z "$seeded" ] || sync -f "$dir"
[ ${#missing[@]} -gt 0 ] || exit 0

serial() { awk '$4 == "SOA" { print $7; exit }' "$1"; }

# RFC 1982
newer() {
  local ahead=$((($(serial "$1") - $(serial "$2")) & 0xffffffff))
  [ "$ahead" -gt 0 ] && [ "$ahead" -lt $((1 << 31)) ]
}

tmp=$(mktemp -d "$dir/fetch.XXXXXX")
trap 'rm -rf "${tmp:?}"' EXIT
for zone in "${missing[@]}"; do
  best="$tmp/$zone.zone" new="$tmp/new"
  for source in "$@"; do
    server="${source%%=*}"
    # "XFR size" is printed only after a whole transfer.
    dig "@$server" -p "$port" -k "$keys/${source#*=}.conf" +time=5 +tries=1 +onesoa +noall +answer +stats "$zone" AXFR >"$new" 2>&1 || true
    if ! grep -q '^;; XFR size' "$new" || ! named-checkzone -q "$zone" "$new"; then
      echo "$zone: not from $server"
    elif [ ! -e "$best" ] || newer "$new" "$best"; then
      echo "$zone: serial $(serial "$new") from $server"
      mv "$new" "$best"
    fi
  done
  if [ ! -e "$best" ]; then
    echo "$zone: lost, and no secondary has it; BIND does not start"
    exit 1
  fi
done
# All or none.
for zone in "${missing[@]}"; do
  rm -f "${dir:?}/${zone:?}.zone.jnl"
  mv "$tmp/$zone.zone" "$dir/$zone.zone"
done
sync -f "$dir"
