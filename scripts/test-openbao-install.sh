#!/usr/bin/env bash
# Test when nixos/modules/openbao-install.sh, the OpenBao agent's install hook, restarts the units that read a secret.
set -euo pipefail

hook="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/nixos/modules/openbao-install.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir "$tmp/bin"
cat >"$tmp/bin/systemctl" <<EOF
#!$BASH
echo "\$*" >>"$tmp/restarts"
EOF
chmod +x "$tmp/bin/systemctl"
: >"$tmp/restarts"

# render <value> <mode> [unit...]: what the agent does after a render.
render() {
  printf '%s\n' "$1" >"$tmp/staged"
  PATH="$tmp/bin:$PATH" bash -euo pipefail "$hook" "$tmp/staged" "$tmp/etc/secret" "$(id -u)" "$(id -g)" "${@:2}"
}

# expect <what> <restarts> <value> <mode>
expect() {
  local got
  got="$(wc -l <"$tmp/restarts") $(cat "$tmp/etc/secret") $(stat -c %a "$tmp/etc/secret")"
  if [ "$got" != "$2 $3 $4" ]; then
    echo "FAIL: $1: expected '$2 $3 $4' (restarts, value, mode), got '$got'" >&2
    exit 1
  fi
}

render one 0400 a.service b.service
expect "the first render installs and restarts" 1 one 400
grep -qx -- "try-restart --no-block a.service b.service" "$tmp/restarts"

render one 0400 a.service b.service
expect "the same value again, as after a boot, restarts nothing" 1 one 400

render one 0440 a.service b.service
expect "a new mode reaches the file without a restart" 1 one 440

render two 0440 a.service b.service
expect "a new value restarts" 2 two 440

render three 0400
expect "a secret without units" 2 three 400

mv "$tmp/etc/secret" "$tmp/elsewhere"
ln -s "$tmp/elsewhere" "$tmp/etc/secret"
render three 0440 a.service
expect "a link to the same contents is replaced" 3 three 440
if [ -L "$tmp/etc/secret" ] || [ "$(stat -c %a "$tmp/elsewhere")" != 400 ]; then
  echo "FAIL: the link stayed, or its target was changed" >&2
  exit 1
fi

[ ! -e "$tmp/etc/secret.openbao-tmp" ] || { echo "FAIL: the temporary file is left behind" >&2; exit 1; }
echo "openbao-install: ok"
