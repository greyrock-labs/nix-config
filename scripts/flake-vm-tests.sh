#!/usr/bin/env bash
# Boot the VM tests (nixos/tests/limine.nix, nas.nix, knot.nix, dhcp.nix, dns.nix and sops.nix). It needs /dev/kvm. Nix runs a test again only when something in
# it changed, so with nothing to test this takes seconds.
# Not here: dhcp-move, a quarter of an hour of rehearsing a move that happens once (docs/ci.md).
# NIX_BUILD_CORES and NIX_MAX_JOBS cap the parallelism as in scripts/flake-build.sh.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=cache.env
. "$here/cache.env"

NIX_KVM=1 exec "$here/nix-in-container.sh" build -L --no-link \
  --option fallback true \
  --cores "${NIX_BUILD_CORES:-0}" --max-jobs "${NIX_MAX_JOBS:-auto}" \
  --option extra-substituters "${NIKS3_SERVER_URL:-$NIKS3_URL}" \
  --option extra-trusted-public-keys "$CACHE_PUBLIC_KEY" \
  .#checks.x86_64-linux.limine .#checks.x86_64-linux.limine-server .#checks.x86_64-linux.nas \
  .#checks.x86_64-linux.knot .#checks.x86_64-linux.dhcp .#checks.x86_64-linux.dns \
  .#checks.x86_64-linux.sops
