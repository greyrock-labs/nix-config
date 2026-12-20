#!/usr/bin/env bash
# Points pkgs/claude-desktop/sources.json at the newest Claude Desktop in Anthropic's apt repository. The version and
# the SHA256 of each .deb come from the repository's Packages index, so nothing is downloaded but the index; Nix takes
# the hex SHA256 as it is. Prints the new version when it changed the file, nothing otherwise.
# Run by .forgejo/workflows/update-claude-desktop.yaml; works the same by hand.
set -euo pipefail

repo=https://downloads.claude.ai/claude-desktop/apt/stable
sources="$(dirname "$0")/../pkgs/claude-desktop/sources.json"

# latest <arch>: "<version> <sha256>" of the newest release for that architecture
latest() {
  curl -fsSL "${repo}/dists/stable/main/binary-$1/Packages" | awk '
    /^Package:/ { pkg = $2 }
    pkg == "claude-desktop" && /^Version:/ { ver = $2 }
    pkg == "claude-desktop" && /^SHA256:/ { print ver, $2 }
  ' | sort -V -k1,1 | tail -n 1
}

read -r amd64_version amd64_sha256 < <(latest amd64)
read -r arm64_version arm64_sha256 < <(latest arm64)

if [[ -z ${amd64_version} || ${amd64_version} != "${arm64_version}" ]]; then
  echo "update-claude-desktop: amd64 (${amd64_version:-none}) and arm64 (${arm64_version:-none}) differ; not updating" >&2
  exit 1
fi

current=$(sed -nE 's/^  "version": "([^"]+)",$/\1/p' "${sources}")
if [[ ${current} == "${amd64_version}" ]]; then
  exit 0
fi

cat >"${sources}" <<EOF
{
  "version": "${amd64_version}",
  "sha256": {
    "amd64": "${amd64_sha256}",
    "arm64": "${arm64_sha256}"
  }
}
EOF
echo "${amd64_version}"
