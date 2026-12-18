#!/bin/bash
# RedTwo.sh — Star Wars Rogue Squadron II - Rogue Leader (Red Two recomp) port launcher
# for ROCKNIX / Retroid Pocket Flip 2 (PortMaster-style port).
#
# Works from two places:
#   /storage/roms/ports/RedTwo.sh          (ES entry; game files in ./redtwo/)
#   /storage/roms/ports/redtwo/RedTwo.sh   (manual/SSH launch next to the game)
#
# Saves live under <portdir>/data (XDG_DATA_HOME) so they survive system updates.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
if [ -x "$DIR/redtwo/red_two" ]; then PORTDIR="$DIR/redtwo"; else PORTDIR="$DIR"; fi

# Double-instance guard: two red_two on one GPU is a lag machine (seen 2026-12-18 — an
# orphaned capture launch plus an ES launch took the game from 60 to 36 fps).
if pgrep -f "redtwo/red_two --disc" >/dev/null 2>&1; then
  echo "RedTwo.sh: red_two already running; not starting a second instance." >&2
  exit 1
fi

export XDG_DATA_HOME="$PORTDIR/data"
mkdir -p "$XDG_DATA_HOME"

# Wayland/Sway env: inherit whatever ES set; fall back to the verified ROCKNIX-on-Flip2 values
# (output DSI-1 1920x1080, sway at /var/run/0-runtime-dir, 4 KiB pages — verified 2026-12-18).
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/var/run/0-runtime-dir}"
export WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-wayland-1}"
export SWAYSOCK="${SWAYSOCK:-$XDG_RUNTIME_DIR/sway-ipc.0.sock}"
export SDL_VIDEODRIVER="${SDL_VIDEODRIVER:-wayland}"

# Register our process name for input_sense's panic-button kill (execute_kill reads
# /tmp/.process-kill-data; runemu's `set_kill stop` leaves it empty for ports, and the
# game_pids tree-walk may not cross the systemd-run --scope boundary). Restored to
# "emulationstation" (the idle value runemu's quit() sets) when we exit.
KILL_DATA=/tmp/.process-kill-data
[ -w /tmp ] && echo "red_two" > "$KILL_DATA" 2>/dev/null || true

"$PORTDIR/red_two" --disc "$PORTDIR/rogue_leader.rvz" &
GAME_PID=$!

# If ES (or anything) terminates this script — the panic button kills the launcher —
# pass the kill on to the game so it does not keep playing behind the frontend.
trap 'kill "$GAME_PID" 2>/dev/null' TERM INT HUP

# Sway/i3 tiles the window into a fraction of the 1920x1080 output; wait for it to map,
# focus it and go fullscreen.
(
  for i in 1 2 3 4 5 6 7 8 9 10; do
    sleep 1
    swaymsg "[app_id=\"red-two\"] focus" >/dev/null 2>&1 && break
  done
  swaymsg "[app_id=\"red-two\"] fullscreen enable" >/dev/null 2>&1 || true
) &
SWAY_PID=$!

wait "$GAME_PID"
kill "$SWAY_PID" 2>/dev/null || true
echo "emulationstation" > "$KILL_DATA" 2>/dev/null || true
