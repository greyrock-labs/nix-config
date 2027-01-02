# Writes the files that hold personal data or secrets, from 1Password, with the owner's own login (the desktop app asks
# for it). Run it by hand after a first login or when a value changes. It never prints a value.
# `op run` reads everything in one call before the first file is written, so a failed read leaves every file as it was.
# Test: scripts/test-home-secrets-sync.sh.
#
# Items read, all in the vault Infrastructure:
#   workstation-dotfiles   git_name, git_email, ssh_public_key, ssh_config
#   sops-age-keys          age_keys
#   github-mise            token
set -euo pipefail
umask 077

if [ -z "${HOME_SECRETS_SYNC_READ:-}" ]; then
  # The agent's account does not open this vault, and op would take it before the owner's login.
  unset OP_SERVICE_ACCOUNT_TOKEN
  export HOME_SECRETS_SYNC_READ=1
  export HSS_GIT_NAME=op://Infrastructure/workstation-dotfiles/git_name
  export HSS_GIT_EMAIL=op://Infrastructure/workstation-dotfiles/git_email
  export HSS_SIGNING_KEY=op://Infrastructure/workstation-dotfiles/ssh_public_key
  export HSS_SSH_CONFIG=op://Infrastructure/workstation-dotfiles/ssh_config
  export HSS_AGE_KEYS=op://Infrastructure/sops-age-keys/age_keys
  export HSS_MISE_TOKEN=op://Infrastructure/github-mise/token
  exec op run -- bash "$0"
fi

for name in HSS_GIT_NAME HSS_GIT_EMAIL HSS_SIGNING_KEY HSS_SSH_CONFIG HSS_AGE_KEYS HSS_MISE_TOKEN; do
  value=${!name:-}
  if [[ $value != *[![:space:]]* || $value == op://* ]]; then
    echo "home-secrets-sync: $name is missing or empty in 1Password; no file was changed" >&2
    exit 1
  fi
done

# write <destination> <mode>   (content on stdin; replaced atomically)
write() {
  local dest=$1 mode=$2 tmp
  mkdir -p "$(dirname "$dest")"
  tmp=$(mktemp "$dest.XXXXXX")
  cat >"$tmp"
  chmod "$mode" "$tmp"
  mv -f "$tmp" "$dest"
  echo "wrote $dest"
}

# git identity (the public part of the git config includes this file)
write "$HOME/.config/git/private" 600 <<GIT
[user]
	name = $HSS_GIT_NAME
	email = $HSS_GIT_EMAIL
	signingkey = $HSS_SIGNING_KEY
GIT

write "$HOME/.ssh/allowed_signers" 600 <<<"$HSS_GIT_EMAIL $HSS_SIGNING_KEY"
write "$HOME/.ssh/config" 600 <<<"${HSS_SSH_CONFIG%$'\n'}"
install -d -m 700 "$HOME/.ssh/controlmasters"

# sops
write "$HOME/.config/sops/age/keys.txt" 600 <<<"${HSS_AGE_KEYS%$'\n'}"

# mise
write "$HOME/.config/mise/github_tokens.toml" 600 <<MISE
[tokens."github.com"]
token = "$HSS_MISE_TOKEN"
MISE

# Files of the time before 1Password.
rm -f "$HOME/.config/mise/secrets.env.toml" "$HOME/.config/home-private/tank-kv-path"
