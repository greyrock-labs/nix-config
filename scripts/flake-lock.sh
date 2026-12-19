#!/usr/bin/env bash
# Add inputs that are missing from flake.lock (after editing flake.nix) without changing the locked
# versions of the others, and write the result back. To bump versions, let Renovate do it.
exec env COPY_BACK=flake.lock "$(dirname "${BASH_SOURCE[0]}")/nix-in-container.sh" flake lock "$@"
