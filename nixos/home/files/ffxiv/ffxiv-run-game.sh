#!/usr/bin/env bash
. "$HOME/.local/share/ffxiv-tools/ffxiv-env-setup.sh"
inhibit_idle "$@"
"$XIVLAUNCHER_PATH"
# Hold the idle inhibitor while the game runs, also when the launcher closed first.
sleep 5
while game_running; do sleep 10; done
