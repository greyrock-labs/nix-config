#!/usr/bin/env bash
# Build hosts' system closures and, in a Forgejo Actions job with OIDC enabled, push them to the binary cache.
# Usage: scripts/flake-build.sh [host...]   (default: every configuration in nixosConfigurations)
# Heavier than flake-check.sh: it downloads the closures from the binary caches (cache.nixos.org and ours) and builds
# what none of them has. All hosts are built in one `nix build`, so what they share is fetched and built once.
# NIX_BUILD_CORES and NIX_MAX_JOBS cap the build's parallelism (defaults: every core, as Nix does).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=cache.env
. "$here/cache.env"
server="${NIKS3_SERVER_URL:-$NIKS3_URL}"

if [ "$#" -gt 0 ]; then
  hosts=("$@")
else
  read -r -a hosts <<<"$("$here/flake-hosts.sh")"
fi
echo "hosts: ${hosts[*]}"

installables=()
for host in "${hosts[@]}"; do
  installables+=(".#nixosConfigurations.${host}.config.system.build.toplevel")
done

out="$("$here/nix-in-container.sh" build --no-link --print-out-paths \
  --option fallback true \
  --cores "${NIX_BUILD_CORES:-0}" --max-jobs "${NIX_MAX_JOBS:-auto}" \
  --option extra-substituters "$server" \
  --option extra-trusted-public-keys "$CACHE_PUBLIC_KEY" \
  "${installables[@]}")"
mapfile -t paths <<<"$out"
printf 'built: %s\n' "${paths[@]}"

if [ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ]; then
  # --inputs-from makes `nixpkgs#...` the flake's locked nixpkgs, so the tools match the lock file.
  "$here/nix-in-container.sh" shell --inputs-from . nixpkgs#niks3 nixpkgs#curl nixpkgs#jq \
    --command sh scripts/niks3-push.sh "${paths[@]}"
else
  echo "no OIDC token in this environment: not pushing to the cache"
fi
