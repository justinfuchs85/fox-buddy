#!/bin/bash
# Put the Fox Cube program on the board over USB, slowly enough that it arrives intact.
#
# Why not the Arduino IDE's Upload button: this board talks USB through a CH343 chip, and with macOS's
# built-in driver it drops bytes when it's sent big bursts, so uploads die with "No more data to read from
# the serial port". This sends the same program in small bursts with tiny pauses. (The idea comes from
# the original desk-buddy project, which hit the same problem on the same board.)
#
# 1. In the Arduino IDE: Sketch > Export Compiled Binary (with the Tools settings from README.md).
# 2. In Terminal, from the fox-buddy folder:  bash cube/flash.sh
#
# Still failing ("serial noise or corruption")? Go slower:  BAUD=115200 CHUNK=32 GAP=0.003 bash cube/flash.sh
#
# The first run sets up esptool (Espressif's flashing tool) in cube/.venv; that needs the internet once.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VENV="$HERE/.venv"
PORT="${PORT:-$(ls /dev/cu.usbmodem* /dev/cu.wchusbserial* 2>/dev/null | head -1 || true)}"
[ -n "$PORT" ] || { echo "No cube found: plug it in with a USB-C data cable (some cables only charge)."; exit 1; }

BUILD="$(ls -d "$HERE"/fox_cube/build/*/ 2>/dev/null | head -1 || true)"
[ -n "$BUILD" ] || { echo "No exported program yet. In the Arduino IDE: Sketch > Export Compiled Binary, then run this again."; exit 1; }

if [ ! -x "$VENV/bin/python" ]; then
  echo "Setting up esptool (once)…"
  python3 -m venv "$VENV" && "$VENV/bin/pip" -q install esptool
fi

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
if command -v lsof >/dev/null && lsof "$PORT" >/dev/null 2>&1; then
  echo "Something else still has $PORT open (quit the Arduino IDE's Serial Monitor, or the IDE):"
  lsof "$PORT"; exit 1
fi

# The four pieces (much less to send than the merged 16 MB image), or the merged image if that's all there is.
BOOT="$(ls "$BUILD"*.bootloader.bin 2>/dev/null | head -1 || true)"
PTAB="$(ls "$BUILD"*.partitions.bin 2>/dev/null | head -1 || true)"
APP="$(ls "$BUILD"*.ino.bin 2>/dev/null | head -1 || true)"
APP0="$(ls "$BUILD"boot_app0.bin ~/Library/Arduino15/packages/esp32/hardware/esp32/*/tools/partitions/boot_app0.bin 2>/dev/null | head -1 || true)"
MERGED="$(ls "$BUILD"*.merged.bin 2>/dev/null | head -1 || true)"
if [ -n "$BOOT" ] && [ -n "$PTAB" ] && [ -n "$APP" ] && [ -n "$APP0" ]; then
  PARTS=(0x0 "$BOOT" 0x8000 "$PTAB" 0xe000 "$APP0" 0x10000 "$APP")
elif [ -n "$MERGED" ]; then
  PARTS=(0x0 "$MERGED")
else
  echo "The export is missing pieces. In the Arduino IDE: Sketch > Export Compiled Binary, then run this again."; exit 1
fi
ls -l "${PARTS[@]:1:1}" >/dev/null 2>&1 || true
echo "Program built $(stat -f '%Sm' "${APP:-$MERGED}" 2>/dev/null || echo '(unknown time)')."

echo "Sending the program to the cube on $PORT. This takes a couple of minutes…"
"$VENV/bin/python" -I - --chip esp32s3 --port "$PORT" --baud "${BAUD:-921600}" --no-stub \
  write_flash --flash_mode dio --flash_size 16MB "${PARTS[@]}" <<'PY'
import os, sys, time, serial, esptool
CHUNK, GAP = int(os.environ.get("CHUNK", "64")), float(os.environ.get("GAP", "0.001"))
_write = serial.Serial.write
def paced(self, data):                                # small bursts with a pause between them
    n = 0
    for i in range(0, len(data), CHUNK):
        n += _write(self, data[i:i + CHUNK]); self.flush(); time.sleep(GAP)
    return n
serial.Serial.write = paced
sys.argv[0] = "esptool"
esptool.main(sys.argv[1:])
PY
echo "Done. If he doesn't appear, press RESET on the board (or unplug it and plug it back in)."
