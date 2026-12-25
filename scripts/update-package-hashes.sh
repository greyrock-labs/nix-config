#!/usr/bin/env bash
# Fill in the hashes of the packages in pkgs/ whose version Renovate moves but whose hashes it cannot know
# (docs/dependencies.md). It covers every pkgs/*/package.nix with a `# renovate:` comment above `version` and
# hashes written as "sha256-...", and rewrites those hashes when, against the base:
# - its `version` changed, or
# - flake.lock changed and it is built with caddy.withPlugins, whose hash also covers nixpkgs' Caddy.
# A hash that changes for any other reason (upstream replaced a release) is left alone, so the build stops on it.
#
# Each hash is replaced with a fake one first and the real one read from Nix's error. Building with the old hash is not
# enough: when the store still has the old download, Nix takes it for the new version without an error.
# Uses the machine's own nix when it has one, else the container (scripts/nix-in-container.sh).
# Usage: scripts/update-package-hashes.sh [base-ref]   (default origin/main)
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
base="$(git merge-base "${1:-origin/main}" HEAD)"
fake="sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
hash_re='"sha256-[A-Za-z0-9+/]{43}="'

if command -v nix >/dev/null; then
  run=(nix --extra-experimental-features "nix-command flakes")
else
  run=(scripts/nix-in-container.sh)
fi

work="$(mktemp -d)"
current=""
# Never leave a fake hash behind when a build fails for another reason.
trap '[ -z "$current" ] || cat "$work/original" >"$current"; rm -rf "$work"' EXIT

version_of() { sed -nE '/# renovate:/{n;s/^ *version = "([^"]+)";$/\1/p;}'; }

lock_changed=false
git diff --quiet "$base" -- flake.lock || lock_changed=true

for file in pkgs/*/package.nix; do
  version="$(version_of <"$file")"
  if [ -z "$version" ] || ! grep -q -E "$hash_re" "$file"; then
    continue
  fi
  old_version="$({ git show "$base:$file" 2>/dev/null || true; } | version_of)"
  if [ "$version" = "$old_version" ] &&
    ! { [ "$lock_changed" = true ] && grep -q 'caddy\.withPlugins' "$file"; }; then
    continue
  fi

  package="$(basename "$(dirname "$file")")"
  echo "$package: ${old_version:-new} -> $version"
  cat "$file" >"$work/original"
  current="$file"
  # In the file's order, one at a time: a later hash (cargoHash) can only be computed from the right source.
  mapfile -t lines < <(grep -n -E "$hash_re" "$file" | cut -d: -f1)
  for line in "${lines[@]}"; do
    sed -i -E "${line}s|$hash_re|\"$fake\"|" "$file"
    "${run[@]}" build --no-link ".#packages.x86_64-linux.$package" >"$work/log" 2>&1 || true
    # A build prints "specified: <fake>" and "got: <real>" on two lines; a fetch during evaluation (fetchTarball) prints
    # "expected '<fake>' but got '<real>'".
    real="$(awk -v fake="$fake" -v q="'" '
      $1 == "specified:" { s = $2 }
      $1 == "got:" && s == fake { print $2; exit }
      (i = index($0, "expected " q fake q " but got " q)) {
        split(substr($0, i), part, q); print part[4]; exit
      }' "$work/log")"
    if [ -z "$real" ]; then
      echo "$package: no hash in Nix's output for line $line of $file:" >&2
      tail -n 40 "$work/log" >&2
      exit 1
    fi
    sed -i "${line}s|$fake|$real|" "$file"
    echo "  line $line: $real"
  done
  current=""
done
