#!/bin/bash
# Put the Fox Cube's program and animations on the board over USB, slowly enough that they arrive intact.
#
# Why not the Arduino IDE's Upload button: this board talks USB through a CH343 chip, and with macOS's
# built-in driver it drops bytes when it's sent big bursts, so uploads die with "No more data to read from
# the serial port". cube/flash.py sends everything in small bursts with tiny pauses, and goes slower by
# itself if something doesn't get through. (The idea comes from the original desk-buddy project.)
#
#   bash cube/flash.sh           the program and the animations (the first time, and after a pull that changes both)
#   bash cube/flash.sh program   just the program (after Sketch > Export Compiled Binary)
#   bash cube/flash.sh frames    just the animations (cube/frames.bin, about 9 MB; pieces already there are skipped,
#                                so if it stops, run it again and it carries on)
#
# The animations go over Wi-Fi when the cube is paired and on the same network as the Mac (under a minute),
# otherwise over USB (many minutes). USB=1 bash cube/flash.sh frames skips the Wi-Fi try.
#
# For the program: in the Arduino IDE, Sketch > Export Compiled Binary first (Tools settings in README.md).
# The first run sets up esptool (Espressif's flashing tool) in cube/.venv; that needs the internet once.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VENV="$HERE/.venv"
PORT="${PORT:-$(ls /dev/cu.usbmodem* /dev/cu.wchusbserial* 2>/dev/null | head -1 || true)}"

WHAT="${1:-all}"
case "$WHAT" in all|program|frames) ;; *) echo "Use: bash cube/flash.sh [program|frames]"; exit 1 ;; esac
BUILD="$(ls -d "$HERE"/fox_cube/build/*/ 2>/dev/null | head -1 || true)"
if [ "$WHAT" != frames ] && [ -z "$BUILD" ]; then
  echo "No exported program yet. In the Arduino IDE: Sketch > Export Compiled Binary, then run this again."
  echo "(Or bash cube/flash.sh frames to send just the animations.)"; exit 1
fi
[ "$WHAT" = program ] || [ -f "$HERE/frames.bin" ] || { echo "cube/frames.bin is missing: git pull, or python3 cube/make_frames.py."; exit 1; }

# Anything else holding the port would break the upload: the link script, and Fox Buddy's bridge, which
# looks for USB boards whenever it isn't talking to the desktop fox. Pause the bridge; it restarts after.
pkill -f "cube/cube_link.py" 2>/dev/null && echo "Stopped cube_link.py (start it again afterwards)." || true
BRIDGE="$HOME/Library/LaunchAgents/com.deskbuddy.bridge.plist"
if [ -f "$BRIDGE" ]; then
  launchctl bootout "gui/$(id -u)/com.deskbuddy.bridge" 2>/dev/null || true
  trap 'launchctl bootstrap "gui/$(id -u)" "$BRIDGE" 2>/dev/null || true; echo "Fox Buddy'"'"'s bridge is back on."' EXIT
  echo "Paused Fox Buddy's bridge while flashing."
  sleep 1
fi

# Over USB: esptool, and a free port.
usb_ready() {
  [ -n "$PORT" ] || { echo "No cube found: plug it in with a USB-C data cable (some cables only charge)."; exit 1; }
  if command -v lsof >/dev/null && lsof "$PORT" >/dev/null 2>&1; then
    echo "Something else still has $PORT open (quit the Arduino IDE, or its Serial Monitor):"
    lsof "$PORT"; exit 1
  fi
  if [ ! -x "$VENV/bin/python" ]; then
    echo "Setting up esptool (once)…"
    python3 -m venv "$VENV" && "$VENV/bin/pip" -q install esptool
  fi
}

# The program's four pieces (much less to send than the merged 16 MB image), or the merged image.
ARGS=(--port "$PORT")
PTAB=""
if [ -n "$BUILD" ]; then
  BOOT="$(ls "$BUILD"*.bootloader.bin 2>/dev/null | head -1 || true)"
  PTAB="$(ls "$BUILD"*.partitions.bin 2>/dev/null | head -1 || true)"
  APP="$(ls "$BUILD"*.ino.bin 2>/dev/null | head -1 || true)"
  APP0="$(ls "$BUILD"boot_app0.bin ~/Library/Arduino15/packages/esp32/hardware/esp32/*/tools/partitions/boot_app0.bin 2>/dev/null | head -1 || true)"
  MERGED="$(ls "$BUILD"*.merged.bin 2>/dev/null | head -1 || true)"
fi
if [ "$WHAT" != frames ]; then
  if [ -n "$BOOT" ] && [ -n "$PTAB" ] && [ -n "$APP" ] && [ -n "$APP0" ]; then
    ARGS+=(--program 0x0 "$BOOT" 0x8000 "$PTAB" 0xe000 "$APP0" 0x10000 "$APP")
  elif [ -n "$MERGED" ]; then
    ARGS+=(--program 0x0 "$MERGED")
  else
    echo "The export is missing pieces. In the Arduino IDE: Sketch > Export Compiled Binary, then run this again."; exit 1
  fi
  echo "Program built $(stat -f '%Sm' "${APP:-$MERGED}" 2>/dev/null || echo '(unknown time)')."
fi
if [ "$WHAT" != frames ]; then
  usb_ready
  "$VENV/bin/python" -I "$HERE/flash.py" "${ARGS[@]}"
fi
if [ "$WHAT" != program ]; then
  if [ -z "${USB:-}" ]; then
    # Just reprogrammed: give it a moment to restart and join Wi-Fi.
    WAIT=10; [ "$WHAT" = all ] && WAIT=40
    set +e; python3 -I "$HERE/flash.py" --wifi "$HERE/frames.bin" --wait "$WAIT"; GOT=$?; set -e
    if [ $GOT -eq 0 ]; then echo "Done."; exit 0; fi
    [ $GOT -eq 3 ] || exit $GOT
  fi
  usb_ready
  FARGS=(--port "$PORT" --frames "$HERE/frames.bin")
  [ -n "$PTAB" ] && FARGS+=(--table "$PTAB")
  echo "Over USB the animations (about 9 MB) take roughly 5 to 25 minutes, depending on how fast the cube's USB copes."
  "$VENV/bin/python" -I "$HERE/flash.py" "${FARGS[@]}"
fi
echo "Done. If he doesn't appear, unplug the cube and plug it back in."
