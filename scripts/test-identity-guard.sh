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
# A session whose environment file puts tgit on PATH as `git`, as claude-tank-setup writes it
mkdir -p "${home}/.claude/session-env/with-shim" "${home}/.claude/session-env/other"
run="${home}/run"
mkdir -p "${run}/bao-claude-code/gh-bin" "${home}/.claude/session-env/path-changed-later"
printf '#!/bin/sh\n' >"${run}/bao-claude-code/tgit"
chmod +x "${run}/bao-claude-code/tgit"
ln -s "${run}/bao-claude-code/tgit" "${run}/bao-claude-code/gh-bin/git"
echo "export PATH=\"${run}/bao-claude-code/gh-bin:\$PATH\"" >"${home}/.claude/session-env/with-shim/sessionstart-hook-0.sh"
cp "${home}/.claude/session-env/with-shim/sessionstart-hook-0.sh" "${home}/.claude/session-env/path-changed-later/"
echo 'export PATH="/opt/other:$PATH"' >"${home}/.claude/session-env/path-changed-later/sessionstart-hook-1.sh"
echo 'export FOO=1' >"${home}/.claude/session-env/other/sessionstart-hook-0.sh"

check() { # check <deny|allow> <command> [session id]
  local got=allow
  if jq -n --arg c "$2" --arg s "${3:-}" '{session_id:$s,tool_input:{command:$c}}' |
    HOME="${home}" XDG_RUNTIME_DIR="${run}" bash "${root}/nixos/home/files/claude/ssh-identity-guard.sh" | grep -q '"permissionDecision": "deny"'; then
    got=deny
  fi
  count=$((count + 1))
  [[ ${got} == "$1" ]] || { failed=$((failed + 1)); echo "FAIL: expected $1, got ${got}: $2"; }
}

B='/run/user/1000/bao-claude-code'
FLAGS='-o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes'

# git: writes and remotes only through tgit, whichever host the remote is on
check deny 'git push origin main'
check deny 'git push https://github.com/greyrock-labs/home-ops.git main'
check deny 'git push https://git.example.org/greyrock-labs/home-ops.git main'
check deny 'git -C /tmp/x commit -m test'
check deny 'cd /tmp && FOO=1 git fetch'
check deny 'bash -c "git pull"'
check deny 'env -i git push'
check allow "${B}/tgit push -u origin x"
check allow '$XDG_RUNTIME_DIR/bao-claude-code/tgit commit -m "git push later"'
check allow 'git status && git diff --stat'
check allow 'git log --oneline -3'

# plain git reads: only in a session where `git` is tgit, and never a write
check allow 'git fetch -q origin; git status -sb' with-shim
check allow 'cd /tmp && git -C /tmp/x fetch --prune origin' with-shim
check allow 'timeout 60 git clone -q https://github.com/greyrock-labs/home-ops' with-shim
check allow 'x=$(git ls-remote origin main)' with-shim
check deny 'git fetch -q origin'
check deny 'git fetch -q origin' other
check deny 'git fetch -q origin' '../with-shim'
check deny 'git fetch -q origin' path-changed-later
mv "${run}/bao-claude-code/tgit" "${run}/tgit.away" # after a reboot, before the setup has run
check deny 'git fetch -q origin' with-shim
mv "${run}/tgit.away" "${run}/bao-claude-code/tgit"
check deny 'git fetch && git push' with-shim
check deny 'git pull' with-shim
check deny 'git commit -m x' with-shim
check deny '/usr/bin/git fetch' with-shim
check deny 'sudo git fetch' with-shim
check deny 'env -i git fetch' with-shim
check deny 'PATH=/usr/bin git fetch' with-shim
check deny 'export PATH=/usr/bin:$PATH; git fetch' with-shim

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
check allow '$XDG_RUNTIME_DIR/bao-claude-code/tssh dns-01.internal.greyrock.io uptime'
check allow 'B=$XDG_RUNTIME_DIR/bao-claude-code; $B/tscp a.txt dns-01.internal.greyrock.io:/tmp/'

# tssh and tscp, taken from claude-tank-setup and run with a stand-in ssh and scp that record their arguments
bin="${home}/bao-claude-code"
mkdir -p "${bin}" "${home}/stub"
sed -n "/^cat >\"\${dir}\/tssh\" <<'EOF'\$/,/^EOF\$/p" "${root}/nixos/home/files/bin/claude-tank-setup" | sed '1d;$d' >"${bin}/tssh"
chmod +x "${bin}/tssh"
ln -s tssh "${bin}/tscp"
printf '#!/bin/sh\necho "$*" >"%s"\n' "${home}/ran" >"${home}/stub/ssh"
chmod +x "${home}/stub/ssh"
cp "${home}/stub/ssh" "${home}/stub/scp"
wrapper() { # wrapper <deny|allow> <tssh|tscp> <arguments...>
  local want="$1" tool="$2" got=unclear status=0
  shift 2
  rm -f "${home}/ran"
  PATH="${home}/stub:${PATH}" "${bin}/${tool}" "$@" 2>/dev/null || status=$?
  [[ ${status} -ne 0 && ! -e ${home}/ran ]] && got=deny
  [[ ${status} -eq 0 && "$(cat "${home}/ran" 2>/dev/null)" == "-F /dev/null -o ControlMaster=no -o ControlPath=none -o IdentityAgent=none -o IdentitiesOnly=yes -i ${bin}/tank_key $*" ]] && got=allow
  count=$((count + 1))
  [[ ${got} == "${want}" ]] || { failed=$((failed + 1)); echo "FAIL: expected ${want}, got ${got}: ${tool} $*"; }
}
wrapper allow tssh dns-01.internal.greyrock.io uptime
wrapper allow tssh -tt -l hassio -o BatchMode=yes home.internal.greyrock.io 'sudo -n true'
wrapper allow tssh dns-01.internal.greyrock.io sed -i s/a/b/ /tmp/x
wrapper allow tssh -p 22 -o StrictHostKeyChecking=accept-new dns-01.internal.greyrock.io
wrapper allow tscp -r -P 22 a.txt dns-01.internal.greyrock.io:/tmp/
wrapper allow tssh -R 8080:localhost:80 dns-01.internal.greyrock.io
wrapper deny tscp -R dns-01.internal.greyrock.io:/tmp/a dns-02.internal.greyrock.io:/tmp/
wrapper deny tscp -rR dns-01.internal.greyrock.io:/tmp/a dns-02.internal.greyrock.io:/tmp/
wrapper deny tssh -i /tmp/other dns-01.internal.greyrock.io
wrapper deny tssh -vi /tmp/other dns-01.internal.greyrock.io
wrapper deny tssh dns-01.internal.greyrock.io -i /tmp/other uptime
wrapper deny tssh -F /tmp/config dns-01.internal.greyrock.io
wrapper deny tssh -J jump.example.org dns-01.internal.greyrock.io
wrapper deny tssh -S /tmp/socket dns-01.internal.greyrock.io
wrapper deny tssh -o IdentityFile=/tmp/other dns-01.internal.greyrock.io
wrapper deny tssh -oidentityagent=/tmp/agent dns-01.internal.greyrock.io
wrapper deny tssh -o 'ProxyCommand nc %h %p' dns-01.internal.greyrock.io
wrapper deny tscp -i /tmp/other a.txt dns-01.internal.greyrock.io:/tmp/
wrapper deny tscp a.txt -o ProxyJump=x dns-01.internal.greyrock.io:/tmp/

echo "$((count - failed)) of ${count} as expected"
((failed == 0))
