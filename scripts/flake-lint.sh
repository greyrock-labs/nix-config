#!/usr/bin/env bash
# Lint the repository and test its scripts (the flake check `lint`, nixos/tests/lint.nix). `nix fmt` fixes the formatting.
exec "$(dirname "${BASH_SOURCE[0]}")/nix-in-container.sh" build -L --no-link .#checks.x86_64-linux.lint
