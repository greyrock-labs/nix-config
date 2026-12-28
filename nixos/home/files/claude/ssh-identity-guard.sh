#!/usr/bin/env bash
# ENFORCED (CLAUDE.md "SSH identity" + "Forgejo identity"):
#  1. every ssh/scp/sftp (and rsync -e ssh) uses Claude's own key, tank_key, with Todd's multiplexed
#     connections and 1Password agent bypassed;
#  2. every git command that commits or talks to a remote runs through tgit (tank on Forgejo,
#     greyrock-agent-smith on GitHub), never plain git;
#  3. every gh call runs through tgh (greyrock-agent-smith), never plain gh, which has the owner's login.
in="$(cat)"
cmd="$(printf '%s' "$in" | jq -r '.tool_input.command // empty')"
[ -z "$cmd" ] && exit 0
deny() {
  jq -n --arg r "BLOCKED (identity rule, enforced): $1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
}
# Match calls against the command's skeleton (shell-skeleton.py): quoted strings, comments and heredocs
# that only feed a program are left out, so the word ssh or git in a jq or Nix expression, a commit
# message or a Python edit script is not a call. If it cannot parse the command, match the raw text.
sk="$(printf '%s' "$cmd" | python3 -I "$HOME/.claude/hooks/shell-skeleton.py" 2>/dev/null)" || sk="$cmd"
KEYRE='bao-claude-code/tank_key([[:space:]"'"'"']|$)'

# ---- 1. ssh / scp / sftp / rsync -e ssh ----
# Exception (the owner's decision): the network gear (Ruckus ICX switches *-c08zp/*-c08pf, MikroTik
# switches *-crs309 and the MikroTik router office-gw) has no key of Claude's, so ssh to it may use the
# owner's login. Only when every host the command
# names is network gear; any other host, IP or user@host keeps the rule below.
SWITCHRE='^([a-z0-9]+-(c08zp|c08pf|crs309)|office-gw)(\.internal\.[a-z0-9.-]+)?$'
switch_only() {
  # The target of every ssh (first non-option argument) and every scp/sftp host:path must be a switch.
  local seg w t n found=0 skip
  # no jump hosts or proxies: they would reach another host with the owner's login
  printf '%s' "$cmd" | grep -Eiq -- '(^|[[:space:]])-J|Proxy(Jump|Command)' && return 1
  while IFS= read -r seg; do
    set -f; set -- $seg; set +f
    t=""; while [ $# -gt 0 ]; do case "${1##*/}" in ssh|scp|sftp) t="${1##*/}"; shift; break;; esac; shift; done
    [ -z "$t" ] && continue
    n=0; skip=0
    for w in "$@"; do
      if [ $skip = 1 ]; then skip=0; continue; fi
      case "$w" in
        -[bcDEeFIiJLlmOoPpQRSWw]) skip=1; continue;;
        -*) continue;;
      esac
      if [ "$t" = ssh ]; then
        [ $n = 0 ] || break
        n=1; w="${w#*@}"
        printf '%s' "$w" | grep -Eq "$SWITCHRE" || return 1; found=1
      else
        case "$w" in *:*) w="${w%%:*}"; w="${w#*@}"
          printf '%s' "$w" | grep -Eq "$SWITCHRE" || return 1; found=1;; esac
      fi
    done
    [ "$t" = ssh ] && [ $n = 0 ] && return 1
  done <<EOS
$(printf '%s' "$sk" | tr ';&|()`' '\n\n\n\n\n\n')
EOS
  [ $found = 1 ]
}
pos='(^|[;&|(`]|\b(timeout [0-9]+|sudo|rtk|exec|command|xargs|time|nohup|env) )[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(/[^[:space:]]*/)?(ssh|scp|sftp)([[:space:]]|$)'
if { printf '%s' "$sk" | grep -Eq "$pos" || printf '%s' "$sk" | grep -Eq 'rsync .* -e[ =]*ssh'; } && ! switch_only; then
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
stripped="$(printf '%s' "$sk" | sed -E 's#[^[:space:]"'"'"']*bao-claude-code/tgit#TGIT#g')"
sub='(commit|commit-tree|merge|rebase|cherry-pick|revert|tag|am|push|pull|fetch|clone|ls-remote|submodule|remote[[:space:]]+update)'
gitre='(^|[;&|(`]|\b(timeout [0-9]+|sudo|rtk|exec|command|xargs|time|nohup|env) )[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(/[^[:space:]]*/)?git([[:space:]]+(-[Cc][[:space:]]+[^[:space:]]+|--[a-z-]+(=[^[:space:]]+)?|-[A-Za-z]))*[[:space:]]+'"$sub"'([[:space:]]|$)'
if printf '%s' "$stripped" | grep -Eq "$gitre"; then
  deny "git commit/merge/rebase/tag/push/pull/fetch/clone must run as my own account through the wrapper: \$XDG_RUNTIME_DIR/bao-claude-code/tgit <args> (e.g. tgit commit -m ...). It uses tank's identity, signing key and login for Forgejo, and greyrock-agent-smith's identity and token in a checkout with a GitHub remote. Plain git would use Todd's identity, signing key, agent or repo config. If tgit is missing, run ~/.local/bin/claude-tank-setup; if that fails, stop and tell Todd."
fi

# ---- 3. gh must go through tgh ----
ghre='(^|[;&|(`]|\b(timeout [0-9]+|sudo|rtk|exec|command|xargs|time|nohup|env|mise (x|exec)[^;&|]* --) )[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(/[^[:space:]]*/)?gh([[:space:]]|$)'
if printf '%s' "$sk" | grep -Eq "$ghre"; then
  deny "gh must run as greyrock-agent-smith through the wrapper, for reads too: \$XDG_RUNTIME_DIR/bao-claude-code/tgh <args> (e.g. tgh api user). Plain gh would use Todd's GitHub login. If tgh is missing, run ~/.local/bin/claude-tank-setup; if that fails, stop and tell Todd."
fi
exit 0
