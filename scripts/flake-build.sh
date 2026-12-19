#!/usr/bin/env bash
# Build a host's system closure (default: desktop). Heavier than flake-check.sh: it downloads the
# closure from the binary caches and builds what no cache has.
set -euo pipefail
host="${1:-desktop}"
exec "$(dirname "${BASH_SOURCE[0]}")/nix-in-container.sh" build --no-link --print-out-paths \
  ".#nixosConfigurations.${host}.config.system.build.toplevel"
