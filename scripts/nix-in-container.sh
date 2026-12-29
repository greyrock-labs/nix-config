#!/usr/bin/env bash
# Run `nix <args>` on this repository in a throwaway container; nothing is installed on the host.
# Stage new files first (`git add`): a flake only sees tracked files. The repository is copied into
# the container (no bind mount, so it also works against a remote daemon such as the CI sidecar),
# which leaves the working tree untouched unless COPY_BACK names a file to bring back (scripts/flake-lock.sh).
#
# CONTAINER_ENGINE selects podman (default) or docker. The `nix-store` volume keeps downloads
# between runs, and `nix-cache` keeps Nix's git cache, so flake inputs such as nixpkgs are unpacked
# once, not on every run. NIX_CONFIG, if set, reaches the container (CI sets min-free/max-free
# there). NIX_KVM=1 gives the container /dev/kvm, for the VM tests (scripts/flake-vm-tests.sh).
# Renovate keeps the image below current.
set -euo pipefail

# renovate: datasource=docker depName=docker.io/nixos/nix
NIX_IMAGE="docker.io/nixos/nix:2.36.1@sha256:0d27df6117ca4a3d8cf24ff931746dcaa0f3a3f1da7daab07e5599df34b30a6a"

cd "$(dirname "${BASH_SOURCE[0]}")/.."

engine="${CONTAINER_ENGINE:-podman}"

devices=()
if [ "${NIX_KVM:-}" = 1 ]; then
  devices=(--device /dev/kvm)
fi

# The arguments reach the container as "$@" of the inner shell, so nothing is re-parsed.
# GitHub Actions OIDC variables (set only in a job with `id-token: write`) reach the container
# so scripts/niks3-oidc-token.sh can mint the cache push token; NIX_BUILD_CORES and NIX_MAX_JOBS reach it for the
# builds scripts/closure-diff.sh runs inside. `-e NAME` forwards a variable only if set.
cid="$("$engine" create -e ACTIONS_ID_TOKEN_REQUEST_URL -e ACTIONS_ID_TOKEN_REQUEST_TOKEN -e NIKS3_SERVER_URL \
  -e NIX_BUILD_CORES -e NIX_MAX_JOBS \
  -e NIX_CONFIG "${devices[@]}" -v nix-store:/nix -v nix-cache:/root/.cache -w /src "$NIX_IMAGE" sh -c '
  git config --global --add safe.directory /src
  exec nix --extra-experimental-features "nix-command flakes" "$@"' sh "$@")"
trap '"$engine" rm -f "$cid" >/dev/null' EXIT

"$engine" cp . "$cid:/src"
"$engine" start -a "$cid"

# COPY_BACK=<path> copies that file out of the container afterwards (used to write flake.lock).
if [ -n "${COPY_BACK:-}" ]; then
  "$engine" cp "$cid:/src/$COPY_BACK" "$COPY_BACK"
fi
