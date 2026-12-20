#!/usr/bin/env bash
# Build a host's system closure (default: todds-desktop) and, in a Forgejo Actions job with OIDC enabled,
# push it to the binary cache. Heavier than flake-check.sh: it downloads the closure from the binary
# caches (cache.nixos.org and ours) and builds what none of them has. NIX_BUILD_CORES and NIX_MAX_JOBS cap the
# build's parallelism (defaults: every core, as Nix does).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=cache.env
. "$here/cache.env"
host="${1:-todds-desktop}"
server="${NIKS3_SERVER_URL:-$NIKS3_URL}"

out="$("$here/nix-in-container.sh" build --no-link --print-out-paths \
  --option fallback true \
  --cores "${NIX_BUILD_CORES:-0}" --max-jobs "${NIX_MAX_JOBS:-auto}" \
  --option extra-substituters "$server" \
  --option extra-trusted-public-keys "$CACHE_PUBLIC_KEY" \
  ".#nixosConfigurations.${host}.config.system.build.toplevel")"
echo "built: $out"

if [ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ]; then
  # --inputs-from makes `nixpkgs#...` the flake's locked nixpkgs, so the tools match the lock file.
  "$here/nix-in-container.sh" shell --inputs-from . nixpkgs#niks3 nixpkgs#curl nixpkgs#jq \
    --command sh scripts/niks3-push.sh "$out"
else
  echo "no OIDC token in this environment: not pushing to the cache"
fi
