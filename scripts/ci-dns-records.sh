#!/usr/bin/env bash
# The CI job's first step: bring kubernetes/dns/dnsendpoint.yaml up to date on the pull request (docs/dns-records.md).
# When the names changed, it commits the file to the pull request's branch and writes pushed=true to $GITHUB_OUTPUT; the
# push starts the checks again on the new commit, so the rest of this run is skipped.
# It pushes with DNS_RECORDS_TOKEN, not the automatic token: Forgejo starts no workflows for what that one does, and
# main's required check would never run on the new commit.
# Usage: PR_BRANCH=<branch> scripts/ci-dns-records.sh [base-ref]   (default origin/main)
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
base="${1:-origin/main}"
file=kubernetes/dns/dnsendpoint.yaml

if ! git diff --name-only "${base}...HEAD" | grep -q -v -E '\.md$'; then
  echo "Only Markdown changed; the DNS records are the same."
  exit 0
fi

scripts/dns-records.sh
if [ -z "$(git status --porcelain -- "$file")" ]; then
  echo "The DNS records are current."
  exit 0
fi
git add -- "$file"
git --no-pager diff --cached -- "$file"

if [ -z "${DNS_RECORDS_TOKEN:-}" ]; then
  echo "The DNS records changed and there is no DNS_RECORDS_TOKEN (a fork, or the secret is missing): run scripts/dns-records.sh and commit the result." >&2
  exit 1
fi

git -c user.name=keymaker -c user.email=keymaker@greyrock.io commit -q -m "DNS records: update the manifest"
# The runner's server URL is the in-cluster address. The token goes in through the environment, not the command line. A
# plain push, never a forced one: it fails if the branch moved on, and the newer commit has a run of its own.
export GIT_ASKPASS="${RUNNER_TEMP:-/tmp}/dns-records-askpass"
# shellcheck disable=SC2016 # expanded when git runs it
printf '#!/bin/sh\ncase "$1" in Username*) echo keymaker ;; *) echo "$DNS_RECORDS_TOKEN" ;; esac\n' >"$GIT_ASKPASS"
chmod 700 "$GIT_ASKPASS"
git push -q "${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}.git" "HEAD:refs/heads/${PR_BRANCH}"
echo "pushed=true" >>"${GITHUB_OUTPUT:-/dev/null}"
echo "Committed the DNS records to ${PR_BRANCH}; the checks run again on that commit."
