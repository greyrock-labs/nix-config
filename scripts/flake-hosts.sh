#!/usr/bin/env bash
# Print the names of every configuration in nixosConfigurations, separated by spaces, so scripts that build or compare
# every host pick up a new host without being edited.
set -euo pipefail
exec "$(dirname "${BASH_SOURCE[0]}")/nix-in-container.sh" eval --raw .#nixosConfigurations \
  --apply 'c: builtins.concatStringsSep " " (builtins.attrNames c)'
