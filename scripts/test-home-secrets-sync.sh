#!/usr/bin/env bash
# Test nixos/home/files/private/home-secrets-sync.sh against a fake `bao`: a failed or incomplete read must leave every
# existing file as it was.
set -euo pipefail

script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/nixos/home/files/private/home-secrets-sync.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

dotfiles='{"git_name":"n","git_email":"e","ssh_public_key":"k","ssh_config":"Host a\n  User b","tank_kv_path":"p"}'
age='{"age_keys.txt":"# created\nkey"}'
mise='{"password":"t"}'
files=(.config/git/private .ssh/allowed_signers .ssh/config .config/home-private/tank-kv-path .config/sops/age/keys.txt
  .config/mise/secrets.env.toml)

# Called by the script under test. An empty answer stands for a failed read.
bao() {
  local answer
  case "${*: -1}" in
    kv/workstation/dotfiles-private) answer=$FAKE_DOTFILES ;;
    kv/admin/sops-age-keys) answer=$FAKE_AGE ;;
    kv/workstation/github-mise) answer=$FAKE_MISE ;;
    *) return 2 ;;
  esac
  [ -n "$answer" ] || return 2
  printf '{"data":{"data":%s}}\n' "$answer"
}
export -f bao

failed=0 count=0
fail() { failed=$((failed + 1)); echo "FAIL: $1"; }
run() { # run <dotfiles> <age> <mise>: in a home whose files all hold "old"
  local file
  rm -rf "${work:?}/home"
  for file in "${files[@]}"; do
    mkdir -p "$(dirname "$work/home/$file")"
    echo old >"$work/home/$file"
  done
  HOME="$work/home" FAKE_DOTFILES="$1" FAKE_AGE="$2" FAKE_MISE="$3" bash "$script" >/dev/null 2>&1
}
keeps() { # keeps <description> <dotfiles> <age> <mise>
  local file
  count=$((count + 1))
  if run "${@:2}"; then fail "$1: exit code 0"; fi
  for file in "${files[@]}"; do
    [ "$(cat "$work/home/$file")" = old ] || fail "$1: changed $file"
  done
}

keeps "dotfiles unreadable" "" "$age" "$mise"
keeps "age keys unreadable" "$dotfiles" "" "$mise"
keeps "mise token unreadable" "$dotfiles" "$age" ""
keeps "a key is missing" "$(jq -c 'del(.ssh_config)' <<<"$dotfiles")" "$age" "$mise"
keeps "a value is empty" "$dotfiles" '{"age_keys.txt":""}' "$mise"
keeps "a value is only a newline" "$dotfiles" '{"age_keys.txt":"\n"}' "$mise"

count=$((count + 1))
run "$dotfiles" "$age" "$mise" || fail "complete: exit code $?"
expect() { [ "$(cat "$work/home/$1")" = "$2" ] || fail "complete: wrong content in $1"; }
expect .config/git/private $'[user]\n\tname = n\n\temail = e\n\tsigningkey = k'
expect .ssh/allowed_signers "e k"
expect .ssh/config $'Host a\n  User b'
expect .config/home-private/tank-kv-path p
expect .config/sops/age/keys.txt $'# created\nkey'
expect .config/mise/secrets.env.toml "MISE_GITHUB_TOKEN='t'"

echo "$count cases, $failed failed"
[ "$failed" -eq 0 ]
