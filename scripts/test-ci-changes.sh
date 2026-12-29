#!/usr/bin/env bash
# Test scripts/ci-changes.sh: commit each case in a temporary repository and compare what it prints.
set -euo pipefail

script="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ci-changes.sh"
repo="$(mktemp -d)"
trap 'rm -rf "$repo"' EXIT
cd "$repo"
g() { git -c user.name=test -c user.email=test@example.org -c commit.gpgsign=false "$@"; }
g init -q
mkdir -p nixos
echo "a module long enough for git to see a rename" >nixos/old.nix
g add -A
g commit -q -m base
base="$(git rev-parse HEAD)"

failed=0 count=0
expect() { # expect <flake> <diff> <description> <arguments of ci-changes.sh...>
  local want got
  want="flake=$1 diff=$2"
  got="$(bash "$script" "${@:4}" 2>/dev/null | paste -sd' ')" || got="exit code $?"
  count=$((count + 1))
  [ "$got" = "$want" ] || { failed=$((failed + 1)); echo "FAIL: $3: expected $want, got $got"; }
}
change() { # change <file...>: a commit on top of base that changes these files
  git checkout -q --detach "$base"
  local file
  for file in "$@"; do
    mkdir -p "$(dirname "$file")"
    echo changed >>"$file"
  done
  g add -A
  g commit -q -m "$*"
}
check() { # check <flake> <diff> <file...>
  change "${@:3}"
  expect "$1" "$2" "${*:3}" "$base" HEAD
}

check false false docs/a.md nixos/README.md
check false false .renovaterc.json5 .renovate/groups.json5
check true false .renovate-example.nix
check true false docs/a.md nixos/global.nix
check true false scripts/ci-flake.sh
check true false .github/workflows/docs-check.yaml
check true true scripts/closure-diff.sh
check true true flake.lock

git checkout -q --detach "$base"
g mv nixos/old.nix old.md
g commit -q -m rename
expect true false "a module renamed to Markdown" "$base" HEAD
expect true false "no changed files" "$base" "$base"

# A merge group: the third argument is the pull request's own commit, which CI tested.
change flake.lock
tested="$(git rev-parse HEAD)"
g commit -q --amend -m "the same files in another commit"
expect false false "the tested tree" "$base" HEAD "$tested"
change flake.lock nixos/global.nix
expect true true "another tree than the tested one" "$base" HEAD "$tested"

echo "$((count - failed)) of $count as expected"
((failed == 0))
