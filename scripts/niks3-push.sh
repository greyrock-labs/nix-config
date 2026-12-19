#!/bin/sh
# Push store paths (and their closure) to the cache, authenticating with a Forgejo Actions ID token.
# Runs inside the Nix container with niks3, curl and jq on PATH (scripts/flake-build.sh).
set -eu
. "$(dirname "$0")/cache.env"
exec niks3 push --server-url "${NIKS3_SERVER_URL:-$NIKS3_URL}" --auth-token-script "sh $(dirname "$0")/niks3-oidc-token.sh" "$@"
