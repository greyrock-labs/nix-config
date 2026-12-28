#!/usr/bin/env bash
# The CI job's first step: fill in the package hashes on the pull request (scripts/update-package-hashes.sh,
# docs/dependencies.md). When one changed, it stages it and writes the commit message to $GITHUB_OUTPUT; the workflow then
# commits it to the pull request's branch (scripts/ci-commit.sh).
# Usage: scripts/ci-package-hashes.sh [base-ref]   (default origin/main)
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

scripts/update-package-hashes.sh "${1:-origin/main}"
if git diff --quiet -- pkgs; then
  echo "The package hashes are current."
  exit 0
fi
git add -- pkgs
git --no-pager diff --cached -- pkgs
echo "message=Package hashes: update" >>"${GITHUB_OUTPUT:-/dev/null}"
echo "A package hash changed: scripts/update-package-hashes.sh writes it locally."
