#!/usr/bin/env bash
# The CI job's first step: fill in the package hashes on the pull request (scripts/update-package-hashes.sh,
# docs/dependencies.md). When one changed, it commits it to the pull request's branch and writes pushed=true to
# $GITHUB_OUTPUT; the push starts the checks again on the new commit, so the rest of this run is skipped.
# It pushes with PACKAGE_HASHES_TOKEN, not the automatic token: Forgejo starts no workflows for what that one does, and
# main's required check would never run on the new commit.
# Usage: PR_BRANCH=<branch> scripts/ci-package-hashes.sh [base-ref]   (default origin/main)
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

scripts/update-package-hashes.sh "${1:-origin/main}"
if git diff --quiet -- pkgs; then
  echo "The package hashes are current."
  exit 0
fi
git --no-pager diff -- pkgs

if [ -z "${PACKAGE_HASHES_TOKEN:-}" ]; then
  echo "A package hash changed and there is no PACKAGE_HASHES_TOKEN (a fork, or the secret is missing): run scripts/update-package-hashes.sh and commit the result." >&2
  exit 1
fi

git -c user.name=keymaker -c user.email=keymaker@greyrock.io commit -q -m "Package hashes: update" -- pkgs
# The runner's server URL is the in-cluster address. The token goes in through the environment, not the command line. A
# plain push, never a forced one: it fails if the branch moved on, and the newer commit has a run of its own.
export GIT_ASKPASS="${RUNNER_TEMP:-/tmp}/package-hashes-askpass"
# shellcheck disable=SC2016 # expanded when git runs it
printf '#!/bin/sh\ncase "$1" in Username*) echo keymaker ;; *) echo "$PACKAGE_HASHES_TOKEN" ;; esac\n' >"$GIT_ASKPASS"
chmod 700 "$GIT_ASKPASS"
git push -q "${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}.git" "HEAD:refs/heads/${PR_BRANCH}"
echo "pushed=true" >>"${GITHUB_OUTPUT:-/dev/null}"
echo "Committed the package hashes to ${PR_BRANCH}; the checks run again on that commit."
