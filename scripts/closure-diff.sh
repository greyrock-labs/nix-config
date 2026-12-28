#!/bin/sh
# Runs inside the Nix container with nvd on PATH (scripts/flake-diff.sh): builds every host in the working copy and at
# <old-rev>, and prints each host's package changes as Markdown on stdout. Build progress goes to stderr.
set -eu
. "$(dirname "$0")/cache.env"
old="$1"
oldref="git+file://$PWD?rev=$old"

n() { nix --extra-experimental-features "nix-command flakes" "$@"; }
hosts() {
  n eval --raw "$1#nixosConfigurations" --apply 'c: builtins.concatStringsSep " " (builtins.attrNames c)'
}
# Out-links in this container are garbage collector roots while it runs: without one, a collection that a later build
# starts by itself (min-free) can delete a closure before it is compared.
roots="$(mktemp -d)"
build() {
  n build --out-link "$roots/$3" --print-out-paths --option fallback true \
    --cores "${NIX_BUILD_CORES:-0}" --max-jobs "${NIX_MAX_JOBS:-auto}" \
    --option extra-substituters "${NIKS3_SERVER_URL:-$NIKS3_URL}" \
    --option extra-trusted-public-keys "$CACHE_PUBLIC_KEY" \
    "$1#nixosConfigurations.$2.config.system.build.toplevel"
}

new_hosts="$(hosts .)"
old_hosts="$(hosts "$oldref")"

# The marker lets scripts/closure-diff-comment.py find and update its own comment.
echo "<!-- closure-diff -->"
echo "## Package changes per host"
echo
echo "Each host's system closure in this pull request against \`$(git rev-parse --short "$old")\`, where it leaves \`main\` (\`nvd diff\`)."
# Clean-ups this lock file makes possible (lib.notices in flake.nix).
notices="$(n eval --raw .#lib.notices --apply 'ns: builtins.concatStringsSep "\n" (map (t: "- " + t) ns)')"
if [ -n "$notices" ]; then
  printf '\n### To clean up\n\n%s\n' "$notices"
fi
for host in $new_hosts; do
  echo
  echo "### $host"
  echo
  case " $old_hosts " in
    *" $host "*) ;;
    *)
      echo "New host: nothing to compare with."
      continue
      ;;
  esac
  new_out="$(build . "$host" "new-$host")"
  old_out="$(build "$oldref" "$host" "old-$host")"
  echo '```'
  nvd --color never diff "$old_out" "$new_out"
  echo '```'
done
for host in $old_hosts; do
  case " $new_hosts " in
    *" $host "*) ;;
    *) printf '\n### %s\n\nRemoved in this pull request.\n' "$host" ;;
  esac
done
