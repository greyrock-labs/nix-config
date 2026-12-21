#!/usr/bin/env bash
# Print, as Markdown, each host's package changes between where the current branch leaves <base-ref> (their merge base)
# and the working tree: `nvd diff` of the two system closures, built (mostly fetched from the caches) in the Nix
# container. CI runs it on pull requests that change flake.lock and posts the result as a comment
# (scripts/ci-flake.sh, scripts/closure-diff-comment.py). Usage: scripts/flake-diff.sh [base-ref]   (default origin/main)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
old="$(git merge-base "${1:-origin/main}" HEAD)"

# --inputs-from makes `nixpkgs#nvd` the flake's locked nixpkgs.
exec "$here/nix-in-container.sh" shell --inputs-from . nixpkgs#nvd --command sh scripts/closure-diff.sh "$old"
