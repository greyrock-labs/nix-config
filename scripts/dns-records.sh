#!/usr/bin/env bash
# Write kubernetes/dns/dnsendpoint.yaml from every host's mySystem.dnsRecords (docs/dns-records.md). Run it after adding,
# changing or removing a name, and commit the result: `nix flake check` fails while the file is out of date.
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
