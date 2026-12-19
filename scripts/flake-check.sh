#!/usr/bin/env bash
# Evaluate every configuration in the flake without building it.
exec "$(dirname "${BASH_SOURCE[0]}")/nix-in-container.sh" flake check --no-build
