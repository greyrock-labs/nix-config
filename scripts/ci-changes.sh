#!/usr/bin/env bash
# Decide what a CI run needs and print it as job outputs (.github/workflows/ci.yaml):
#   flake=true|false  lint, evaluate, build and test
#   diff=true|false   compare every host's packages with main (scripts/flake-diff.sh)
# It names what may be skipped, never what has to be built, so a file nobody thought of gets a full run. Skipped are
# Markdown and Renovate's configuration, which nothing in the flake reads, and a merge group whose files are exactly those
# the pull request was tested with. Test: scripts/test-ci-changes.sh.
# Usage: scripts/ci-changes.sh <base> <head> [<tested commit>]
set -euo pipefail

base="${1:?usage: $0 <base> <head> [<tested commit>]}"
head="${2:?usage: $0 <base> <head> [<tested commit>]}"
tested="${3:-}"

# --no-renames lists the old name too: a module renamed to a .md file is still a change to the module.
changed="$(git diff --no-renames --name-only "$base" "$head")"
printf 'Changed:\n%s\n' "$changed" >&2

flake=true
diff=false
if [ -n "$tested" ] && [ "$(git rev-parse "$head^{tree}")" = "$(git rev-parse "$tested^{tree}")" ]; then
  echo "The same files as $tested, which CI tested." >&2
  flake=false
elif [ -n "$changed" ] && ! grep -qvE '\.md$|^\.renovaterc\.json5$|^\.renovate/[^/]+\.json5$' <<<"$changed"; then
  echo "Only Markdown or Renovate's configuration changed." >&2
  flake=false
elif grep -qxE 'flake\.lock|scripts/(closure-diff\.sh|flake-diff\.sh|closure-diff-comment\.py)' <<<"$changed"; then
  diff=true
fi

printf 'flake=%s\ndiff=%s\n' "$flake" "$diff" | tee /dev/stderr
