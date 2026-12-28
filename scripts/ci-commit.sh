#!/usr/bin/env bash
# Commit what an earlier step of the CI job staged as the commit App, and push it to the pull request's branch. CI runs on
# a commit pushed with the App's token, which it would not with the job's automatic token, so main's required check would
# never run on it (docs/dependencies.md, "Package hashes").
# Usage: scripts/ci-commit.sh <branch> <message>
# Environment: GITHUB_API_URL, GITHUB_SERVER_URL and GITHUB_REPOSITORY (set by the runner), GH_TOKEN (the App's token)
# and APP_SLUG (the App's name in URLs).
set -euo pipefail

branch="${1:?usage: $0 <branch> <message>}"
message="${2:?usage: $0 <branch> <message>}"
: "${GH_TOKEN:?}" "${APP_SLUG:?}" "${GITHUB_API_URL:?}" "${GITHUB_SERVER_URL:?}" "${GITHUB_REPOSITORY:?}"

# GitHub links the commit to the App by the number of its bot user in the address.
id="$(curl -sSf "${GITHUB_API_URL}/users/${APP_SLUG}%5Bbot%5D" | jq -er .id)"
git -c user.name="${APP_SLUG}[bot]" -c user.email="${id}+${APP_SLUG}[bot]@users.noreply.github.com" commit -q -m "$message"

# The token goes in through the environment, not the command line. A plain push, never a forced one: it fails if the
# branch moved on, and the newer commit has a run of its own.
export GIT_ASKPASS="${RUNNER_TEMP:-/tmp}/commit-askpass"
# shellcheck disable=SC2016 # expanded when git runs it
printf '#!/bin/sh\ncase "$1" in Username*) echo x-access-token ;; *) echo "$GH_TOKEN" ;; esac\n' >"$GIT_ASKPASS"
chmod 700 "$GIT_ASKPASS"
git push -q "${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}.git" "HEAD:refs/heads/${branch}"
echo "Committed \"${message}\" to ${branch}; the checks run again on that commit."
