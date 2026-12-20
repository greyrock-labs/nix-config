#!/usr/bin/env bash
# The CI job: evaluate every configuration, then, when the pull request changes anything the desktop build reads,
# build the desktop and push it to the binary cache. One job, one container host, so the Nix image and the
# evaluation are not paid for twice. Usage: scripts/ci-flake.sh [base-ref]   (default origin/main)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
base="${1:-origin/main}"

"$here/flake-check.sh"

# What the build reads: the flake, its lock, the modules, the packages and the build and cache scripts.
inputs='^(flake\.nix|flake\.lock|nixos/|pkgs/|scripts/(nix-in-container|flake-build|niks3-oidc-token|niks3-push)\.sh|scripts/cache\.env|\.forgejo/workflows/flake-check\.yaml)'

if git diff --name-only "${base}...HEAD" | grep -E -q "$inputs"; then
  "$here/flake-build.sh" desktop
else
  echo "No build inputs changed against ${base}; evaluation only."
fi
