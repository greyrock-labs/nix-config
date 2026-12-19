#!/bin/sh
# Token script for `niks3 push --auth-token-script`: mints a short-lived Forgejo Actions ID token for
# the cache and prints it as {"token", "expires_at"} JSON on stdout (logs go to stderr). Runs inside the
# Nix container; the variables are set by the job when the workflow has `enable-openid-connect: true`.
set -eu
. "$(dirname "$0")/cache.env"

jwt="$(curl -sf -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=$NIKS3_URL" | jq -r .value)"
claims="$(printf %s "$jwt" | jq -R 'split(".")[1] | gsub("-";"+") | gsub("_";"/") | @base64d | fromjson')"

# The claims are not secret; logging them shows which identity the server will see.
printf %s "$claims" | jq -c '{iss, aud, sub, repository, repository_owner}' >&2

jq -n --arg token "$jwt" --arg expires_at "$(printf %s "$claims" | jq -r '.exp | todate')" \
  '{token: $token, expires_at: $expires_at}'
