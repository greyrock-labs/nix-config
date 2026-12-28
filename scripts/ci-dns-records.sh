#!/usr/bin/env bash
# A step of the CI job: bring kubernetes/dns/dnsendpoint.yaml up to date on the pull request (docs/dns-records.md).
# When the names changed, it stages the file and writes the commit message to $GITHUB_OUTPUT; the workflow then commits it
# to the pull request's branch (scripts/ci-commit.sh).
# Usage: scripts/ci-dns-records.sh [base-ref]   (default origin/main)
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

echo "message=DNS records: update the manifest" >>"${GITHUB_OUTPUT:-/dev/null}"
echo "The DNS records changed: scripts/dns-records.sh writes them locally."
