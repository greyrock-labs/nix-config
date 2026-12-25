#!/usr/bin/env bash
# Write kubernetes/dns/dnsendpoint.yaml from every host's mySystem.dnsRecords (docs/dns-records.md). CI runs it on
# every pull request and commits the result there (scripts/ci-dns-records.sh), so there is no need to run it by hand.
# Uses the machine's own nix when it has one, else the container (scripts/nix-in-container.sh).
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
out=kubernetes/dns/dnsendpoint.yaml

if command -v nix >/dev/null; then
  run=(nix --extra-experimental-features "nix-command flakes")
else
  run=(scripts/nix-in-container.sh)
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
"${run[@]}" eval --raw .#lib.dnsEndpoint >"$tmp"
mkdir -p "$(dirname "$out")"
cat "$tmp" >"$out"
echo "Wrote $out"
