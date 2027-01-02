#!/usr/bin/env bash
# Test nixos/home/files/private/home-secrets-sync.sh against a fake `op`: a failed or incomplete read must leave every
# existing file as it was.
set -euo pipefail

script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/nixos/home/files/private/home-secrets-sync.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

files=(.config/git/private .ssh/allowed_signers .ssh/config .config/sops/age/keys.txt .config/mise/github_tokens.toml)
old=(.config/mise/secrets.env.toml .config/home-private/tank-kv-path)

# `op run -- <command>`: every variable that is a reference gets its value from FAKE_<item>_<field>. One that is not set
# stands for a failed read, and op then does not start the command.
mkdir "$work/bin"
cat >"$work/bin/op" <<FAKE
#!$(command -v bash)
[ -z "\${OP_SERVICE_ACCOUNT_TOKEN:-}" ] && [ "\$1 \$2" = "run --" ] || exit 2
shift 2
while IFS='=' read -r name ref; do
  key=\${ref#op://Infrastructure/}
  [ "\$key" != "\$ref" ] || exit 2
  key=FAKE_\${key//[-\/]/_}
  [ -n "\${!key+set}" ] || exit 1
  export "\$name=\${!key}"
done < <(env | grep '=op://')
exec "\$@"
FAKE
chmod +x "$work/bin/op"

failed=0 count=0
fail() { failed=$((failed + 1)); echo "FAIL: $1"; }
run() { # run [NAME=value… | -u NAME]: in a home whose files all hold "old"
  local file
  rm -rf "${work:?}/home"
  for file in "${files[@]}" "${old[@]}"; do
    mkdir -p "$(dirname "$work/home/$file")"
    echo old >"$work/home/$file"
  done
  env HOME="$work/home" PATH="$work/bin:$PATH" OP_SERVICE_ACCOUNT_TOKEN=agent \
    FAKE_workstation_dotfiles_git_name=n FAKE_workstation_dotfiles_git_email=e FAKE_workstation_dotfiles_ssh_public_key=k \
    FAKE_workstation_dotfiles_ssh_config=$'Host a\n  User b\n' FAKE_sops_age_keys_age_keys=$'# created\nkey' \
    FAKE_github_mise_token=t "$@" bash "$script" >/dev/null 2>&1
}
keeps() { # keeps <description> <env arguments>
  local file
  count=$((count + 1))
  if run "${@:2}"; then fail "$1: exit code 0"; fi
  for file in "${files[@]}" "${old[@]}"; do
    [ "$(cat "$work/home/$file")" = old ] || fail "$1: changed $file"
  done
}

keeps "a field cannot be read" env -u FAKE_workstation_dotfiles_ssh_config
keeps "the token cannot be read" env -u FAKE_github_mise_token
keeps "a value is empty" FAKE_sops_age_keys_age_keys=
keeps "a value is only a newline" FAKE_sops_age_keys_age_keys=$'\n'

count=$((count + 1))
run || fail "complete: exit code $?"
expect() { [ "$(cat "$work/home/$1")" = "$2" ] || fail "complete: wrong content in $1"; }
expect .config/git/private $'[user]\n\tname = n\n\temail = e\n\tsigningkey = k'
expect .ssh/allowed_signers "e k"
expect .ssh/config $'Host a\n  User b'
expect .config/sops/age/keys.txt $'# created\nkey'
expect .config/mise/github_tokens.toml $'[tokens."github.com"]\ntoken = "t"'
for file in "${old[@]}"; do [ ! -e "$work/home/$file" ] || fail "complete: $file is still there"; done

echo "$count cases, $failed failed"
[ "$failed" -eq 0 ]
