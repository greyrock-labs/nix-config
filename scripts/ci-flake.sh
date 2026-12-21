#!/usr/bin/env bash
# The CI job: evaluate every configuration, then, when the pull request changes anything the desktop build reads,
# build the desktop and push it to the binary cache. One job, one container host, so the Nix image and the
# evaluation are not paid for twice. A pull request that changes only Markdown skips both: no configuration reads a
# .md file, and the Docs check job covers the docs. Usage: scripts/ci-flake.sh [base-ref]   (default origin/main)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
base="${1:-origin/main}"

changed="$(git diff --name-only "${base}...HEAD")"
if [ -n "$changed" ] && ! grep -v -q -E '\.md$' <<<"$changed"; then
  echo "Only Markdown changed against ${base}; nothing to evaluate."
  exit 0
fi

# The `nix` runner label keeps Docker's data between jobs, so remove containers a cancelled job left behind.
if [ "${GITHUB_ACTIONS:-}" = true ]; then
  "${CONTAINER_ENGINE:-podman}" container prune -f >/dev/null
fi

"$here/flake-check.sh"

# What the build reads: the flake, its lock, the modules, the packages and the build and cache scripts.
inputs='^(flake\.nix|flake\.lock|nixos/|pkgs/|scripts/(nix-in-container|flake-build|niks3-oidc-token|niks3-push)\.sh|scripts/cache\.env)'
workflow=.forgejo/workflows/flake-check.yaml

# True when the pull request changes what the build reads. The workflow file counts only when a line other than a
# comment changed (it sets the runner, the cache URL and the build limits), so a comment edit does not start a build.
build_inputs_changed() {
  local files code
  files="$(git diff --name-only "${base}...HEAD")"
  if grep -E -q "$inputs" <<<"$files"; then
    return 0
  fi
  code="$(git diff -U0 "${base}...HEAD" -- "$workflow" | grep -E '^[+-]' | grep -v -E '^(\+\+\+|---)' | grep -v -E '^[+-][[:space:]]*#' || true)"
  [ -n "$code" ]
}

if build_inputs_changed; then
  "$here/flake-build.sh" todds-desktop
else
  echo "No build inputs changed against ${base}; evaluation only."
fi
