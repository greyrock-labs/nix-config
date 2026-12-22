#!/usr/bin/env bash
# Starts ACT only after the game window is up (ACT crashed when it attached during game startup).

. "$HOME/.local/share/ffxiv-tools/ffxiv-env-setup.sh"
inhibit_idle "$@"
cd "$WINEPREFIX" || exit 1
"$XIVLAUNCHER_PATH" &
LAUNCHER_PID=$!

# 1. Wait for the game to start. Give up if the launcher closes without starting it.
until game_running; do
    if ! kill -0 "$LAUNCHER_PID" 2>/dev/null && ! game_running; then exit 0; fi
    sleep 2
done
GAME_START=$(date -d '-10 seconds' '+%Y-%m-%d %H:%M:%S')  # back-dated: Dalamud's session can start before we notice the game

# 2. Wait until Dalamud's log for this session shows the game window (swapchain) is ready.
#    Fall back after 3 minutes so ACT always starts.
DLOG="$HOME/.xlcore/logs/dalamud.log"
for _ in $(seq 1 90); do
    game_running || exit 0
    if awk -v t="$GAME_START" '
        /Initializing a session\.\./ { s = (substr($0,1,19) >= t) }
        s && /S W A P C H A I N/ { f=1 }
        END { exit !f }' "$DLOG" 2>/dev/null; then
        break
    fi
    sleep 2
done
sleep 10

mkdir -p "$HOME/.cache/nvidia/ACT"
__GL_SHADER_DISK_CACHE_PATH="$HOME/.cache/nvidia/ACT" "$PROTON_DIST_PATH/bin/wine64" "$(cat "$WINEPREFIX/.ACT_Location")/Advanced Combat Tracker.exe" &
ACT_PID=$!

# 3. Close ACT with the game. Once ACT has been attached to the game it hangs ("not responding") when closed, with the
#    game running or not; it did on CachyOS too. When the game has been gone for 10 seconds (not just restarting), stop
#    every Wine process left on the prefix: ACT, its overlay browser processes and the Wine server.
while kill -0 "$ACT_PID" 2>/dev/null; do
    if ! game_running; then
        sleep 10
        game_running && continue
        "$PROTON_DIST_PATH/bin/wineserver" -k
        break
    fi
    sleep 5
done
wait "$ACT_PID"
# Hold the idle inhibitor while the game runs, also when ACT was closed first.
while game_running; do sleep 10; done
