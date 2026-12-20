#!/usr/bin/env bash
# ENFORCED (CLAUDE.md "SSH identity" + "Forgejo identity"):
#  1. every ssh/scp/sftp (and rsync -e ssh) uses Claude's own key, tank_key, with Todd's multiplexed
#     connections and 1Password agent bypassed;
#  2. every git command that commits or talks to a remote runs through tgit (tank identity, tank signing
#     key, tank's ssh key / fjo token), never plain git.
in="$(cat)"
cmd="$(printf '%s' "$in" | jq -r '.tool_input.command // empty')"
[ -z "$cmd" ] && exit 0
deny() {
  jq -n --arg r "BLOCKED (identity rule, enforced): $1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
}
KEYRE='bao-claude-code/tank_key([[:space:]"'"'"']|$)'

# ---- 1. ssh / scp / sftp / rsync -e ssh ----
pos='(^|[;&|(`]|/usr/bin/|/bin/|\b(timeout [0-9]+|sudo|rtk|exec|command|xargs|time|nohup) )[[:space:]]*(ssh|scp|sftp)([[:space:]]|$)'
if printf '%s' "$cmd" | grep -Eq "$pos" || printf '%s' "$cmd" | grep -Eq 'rsync .* -e[ =]*"?ssh'; then
  missing=""
  for need in 'ControlMaster=no' 'ControlPath=none' 'IdentityAgent=none' 'IdentitiesOnly=yes'; do
    printf '%s' "$cmd" | grep -q -- "$need" || missing="$missing -o $need"
  done
  printf '%s' "$cmd" | grep -Eq -- "-i[[:space:]=]+[\"']?[^[:space:]\"']*$KEYRE" \
    || missing="$missing -i \$XDG_RUNTIME_DIR/bao-claude-code/tank_key (my own key; no other key, no variable)"
  if printf '%s' "$cmd" | grep -Eq -- '(\.ssh/|1password|agent\.sock|id_(ed25519|rsa|ecdsa))'; then
    missing="$missing (nothing of Todd's: no ~/.ssh path, id_* key or 1Password agent)"
  fi
  [ -n "$missing" ] && deny "ssh/scp/sftp must use my own key and bypass Todd's connections. Missing:$missing. Required on every call: -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -i \$XDG_RUNTIME_DIR/bao-claude-code/tank_key. If I have no key of my own for the device, stop and tell Todd."
fi

# ---- 2. git that commits or touches a remote must go through tgit ----
stripped="$(printf '%s' "$cmd" | sed -E 's#[^[:space:]"'"'"']*bao-claude-code/tgit#TGIT#g')"
sub='(commit|commit-tree|merge|rebase|cherry-pick|revert|tag|am|push|pull|fetch|clone|ls-remote|submodule|remote[[:space:]]+update)'
gitre='(^|[;&|(`]|\b(timeout [0-9]+|sudo|rtk|exec|command|xargs|time|nohup|env) )[[:space:]]*(/usr/bin/|/bin/)?git([[:space:]]+(-[Cc][[:space:]]+[^[:space:]]+|--[a-z-]+(=[^[:space:]]+)?|-[A-Za-z]))*[[:space:]]+'"$sub"'([[:space:]]|$)'
if printf '%s' "$stripped" | grep -Eq "$gitre"; then
  deny "git commit/merge/rebase/tag/push/pull/fetch/clone must run as tank through the wrapper: \$XDG_RUNTIME_DIR/bao-claude-code/tgit <args> (e.g. tgit commit -m ...). It sets tank's identity, signs with tank's signing key and uses tank's ssh key or fjo token. Plain git would use Todd's identity, signing key, agent or repo config. If tgit is missing, run ~/.local/bin/claude-tank-setup; if that fails, stop and tell Todd."
fi
exit 0
