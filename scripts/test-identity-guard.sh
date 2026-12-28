#!/usr/bin/env bash
# Test Claude Code's identity guard (nixos/home/files/claude/ssh-identity-guard.sh) in this checkout: feed it commands the
# way the PreToolUse hook does and compare the answer. Runs none of the commands.
# shellcheck disable=SC2016 # the guard sees variables and substitutions unexpanded
set -Eeuo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
home="$(mktemp -d)"
trap 'rm -rf "${home}"' EXIT
mkdir -p "${home}/.claude/hooks"
cp "${root}/nixos/home/files/claude/shell-skeleton.py" "${home}/.claude/hooks/"

failed=0 count=0
check() { # check <deny|allow> <command>
  local got=allow
  if jq -n --arg c "$2" '{tool_input:{command:$c}}' |
    HOME="${home}" bash "${root}/nixos/home/files/claude/ssh-identity-guard.sh" | grep -q '"permissionDecision": "deny"'; then
    got=deny
  fi
  count=$((count + 1))
  [[ ${got} == "$1" ]] || { failed=$((failed + 1)); echo "FAIL: expected $1, got ${got}: $2"; }
}

B='/run/user/1000/bao-claude-code'
FLAGS='-o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes'

# git: writes and remotes only through tgit, whichever forge the remote is on
check deny 'git push origin main'
check deny 'git push https://github.com/greyrock-labs/home-ops.git main'
check deny 'git push https://git.greyrock.io/greyrock-labs/home-ops.git main'
check deny 'git -C /tmp/x commit -m test'
check deny 'cd /tmp && FOO=1 git fetch'
check deny 'bash -c "git pull"'
check allow "${B}/tgit push -u origin x"
check allow '$XDG_RUNTIME_DIR/bao-claude-code/tgit commit -m "git push later"'
check allow 'git status && git diff --stat'
check allow 'git log --oneline -3'

# gh: only through tgh, reads included
check deny 'gh pr list'
check deny 'gh api user'
check deny 'gh auth token'
check deny 'GH_TOKEN=x gh api user'
check deny 'echo hi; gh pr create --fill'
check deny 'x=$(gh api user)'
check deny 'echo "$(gh api user)"'
check deny 'mise x -- gh pr list'
check deny '/home/todd/.local/share/mise/installs/gh/latest/bin/gh api user'
check deny 'timeout 30 gh run list'
check allow "${B}/tgh api user"
check allow '$XDG_RUNTIME_DIR/bao-claude-code/tgh pr create --title "use gh here"'
check allow 'command -v gh'
check allow 'ls ~/.config/gh/ && grep -rn "gh pr" docs'
check allow 'curl -s https://api.github.com/repos/greyrock-labs/home-ops'

# ssh: only with tank_key and the owner's connections bypassed, except to the network gear
check deny 'ssh dns-01.internal.greyrock.io uptime'
check deny "ssh ${FLAGS} -i ~/.ssh/id_ed25519 dns-01.internal.greyrock.io uptime"
check allow "ssh ${FLAGS} -i ${B}/tank_key dns-01.internal.greyrock.io uptime"
check allow 'ssh office-gw.internal.greyrock.io /system/resource/print'

echo "$((count - failed)) of ${count} as expected"
((failed == 0))
