#!/usr/bin/env bash
. "$HOME/.local/share/ffxiv-tools/ffxiv-env-setup.sh"
cd "$WINEPREFIX" || exit 1
mkdir -p "$HOME/.cache/nvidia/ACT"
__GL_SHADER_DISK_CACHE_PATH="$HOME/.cache/nvidia/ACT" "$PROTON_DIST_PATH/bin/wine64" "$(cat "$WINEPREFIX/.ACT_Location")/Advanced Combat Tracker.exe"
