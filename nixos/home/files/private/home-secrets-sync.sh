# Writes the files that hold personal data or secrets, from OpenBao, with the owner's own login (`bao-login`, or
# BAO_TOKEN in the environment). Run it by hand after a first login or when a value changes. It never prints a value.
#
# OpenBao paths read (all existing, one consumer each):
#   kv/workstation/dotfiles-private                git_name, git_email, ssh_public_key, ssh_config, tank_kv_path
#   kv/admin/sops-age-keys                         age_keys.txt
#   kv/workstation/github-mise                     password
set -euo pipefail
umask 077

addr=https://bao.greyrock.io

doc() { bao kv get -address="$addr" -format=json "$1"; }
field() { jq -er --arg k "$2" '.data.data[$k]' <<<"$1"; }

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

private=$(doc kv/workstation/dotfiles-private)
name=$(field "$private" git_name)
email=$(field "$private" git_email)
signing_key=$(field "$private" ssh_public_key)

# git identity (the public part of the git config includes this file)
write "$HOME/.config/git/private" 600 <<GIT
[user]
	name = $name
	email = $email
	signingkey = $signing_key
GIT

write "$HOME/.ssh/allowed_signers" 600 <<<"$email $signing_key"
field "$private" ssh_config | write "$HOME/.ssh/config" 600
install -d -m 700 "$HOME/.ssh/controlmasters"

field "$private" tank_kv_path | write "$HOME/.config/home-private/tank-kv-path" 600

# sops
field "$(doc kv/admin/sops-age-keys)" age_keys.txt | write "$HOME/.config/sops/age/keys.txt" 600

# mise
token=$(field "$(doc kv/workstation/github-mise)" password)
write "$HOME/.config/mise/secrets.env.toml" 600 <<<"MISE_GITHUB_TOKEN='$token'"
