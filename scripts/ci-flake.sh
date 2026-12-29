#!/usr/bin/env bash
# A step of the `Flake check` job: evaluate every configuration, build every host's system closure and every package, and push
# them to the binary cache. With CI_DIFF=true it also writes each host's package changes against main as Markdown to
# $CLOSURE_DIFF_OUT, which the workflow posts on the pull request. scripts/ci-changes.sh decides whether the job runs
# and sets CI_DIFF.
# Usage: scripts/ci-flake.sh [base-ref]   (default origin/main)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

"$here/flake-check.sh"
"$here/flake-build.sh"
if [ "${CI_DIFF:-false}" = true ]; then
  "$here/flake-diff.sh" "${1:-origin/main}" >"${CLOSURE_DIFF_OUT:?}"
fi
