# Fox Cube

Narmeset on a little desk display: a **Waveshare ESP32-S3-LCD-1.3** (240 × 240), ideally in its prism
cube, plugged into the Mac with USB. He plays the same moods as on your desktop, at 12 frames a second.

```
Fox Buddy's bridge ──(his mood)──> cube_link.py on the Mac ──(USB)──> the cube
```

What's here:

| File | What it is |
|---|---|
| `fox_cube/fox_cube.ino` | The cube's program (Arduino). |
| `fox_cube/frames.h` | His moods as pictures, made by `make_frames.py`. Already made: you don't need to run it. |
| `fox_cube/partitions.csv` | Extra room for the pictures, only needed for 24 frames a second (see below). |
| `cube_link.py` | Setup checks (`--doctor`, `--orient`, `--nudge`), and the link for when Fox Buddy can't drive the cube himself. |
| `flash.sh` | Puts the program on the cube (the Arduino IDE's Upload button tends to fail on this board). |
| `make_frames.py`, `export.html` | Redraw `frames.h` after changing his drawings. |

## 1. Set up the Arduino IDE (once)

1. Install the [Arduino IDE](https://www.arduino.cc/en/software) (version 2).
2. **Settings › Additional boards manager URLs**: add
   `https://espressif.github.io/arduino-esp32/package_esp32_index.json`
3. **Boards Manager**: install **esp32 by Espressif Systems**.
4. **Library Manager**: install **GFX Library for Arduino** (by Moon On Our Nation) and **JPEGDEC** (by Larry Bank).

## 2. Put the program on the cube

1. Plug the cube into the Mac with a USB-C **data** cable (some cables only charge).
2. Open `cube/fox_cube/fox_cube.ino` in the Arduino IDE.
3. In the **Tools** menu:
   - Board: **ESP32S3 Dev Module**
   - Port: the one that looks like `/dev/cu.usbmodem…`
   - USB CDC On Boot: **Disabled** (the USB-C port goes through a separate USB chip, not the ESP32's own USB)
   - Flash Size: **16MB (128Mb)**
   - Partition Scheme: **16M Flash (3MB APP/9.9MB FATFS)** (the default is far too small for his pictures)
   - PSRAM: **OPI PSRAM** (not required, harmless)
4. **Sketch › Export Compiled Binary.** This only builds the program (a minute or so; the pictures are big).
5. In Terminal, from the fox-buddy folder: `bash cube/flash.sh`. It sends the program to the cube in small,
   paced bursts; the first run also sets up Espressif's flashing tool. A couple of minutes.

Why not the Upload button: the board's USB goes through a CH343 chip that, with macOS's built-in driver,
drops data during a normal upload ("No more data to read from the serial port"). The original desk-buddy
project hit the same thing on this board and paced its uploads; `flash.sh` does the same.

He should appear and wake up (press **RESET** or replug if he doesn't). With nothing telling him
otherwise, he settles into a dimmer idle after a minute.

If `flash.sh` can't connect: unplug the cube, hold **BOOT**, plug it back in, let go, and run it again.

## 3. Connect him to Fox Buddy

Nothing to do, from Fox Buddy 1.1.15: plug the cube in and within a few seconds Fox Buddy finds it and
it follows along. (Fox Buddy's helper looks for USB devices that answer like a Fox Cube; anything else
plugged in is left alone.) `python3 cube/cube_link.py --doctor` tells you whether it's connected.

On an older Fox Buddy, or with Just the Fox (no helper), run the link yourself and leave the window open:

```
python3 cube/cube_link.py
```

## If something looks off

- **The screen stays dark.** Check the backlight pin: `PIN_LCD_BL` near the top of `fox_cube.ino` is 20;
  some board revisions use 4.
- **Colours look wrong** (blue fox, or a negative). Change `true /* IPS */` to `false` in the line that
  starts `Arduino_GFX *gfx`.
- **He's upside down, back to front or off-centre, or too bright.** With Fox Buddy running, right-click the
  fox › **Fox Cube**: Turn Around, Turn a Quarter, Mirror Left to Right, the Nudge items and Brightness.
  The cube remembers each one, so there's nothing to rebuild. Without Fox Buddy: `python3 cube/cube_link.py
  --orient` and `--nudge` do the same from the Terminal.
- **Flashing says the port is busy.** Right-click › Fox Cube › switch off **Use the Cube** first (flash.sh
  also pauses Fox Buddy's helper by itself), and switch it back on afterwards.
- **"Text section exceeds available space"** or **"Sketch too big"**. Check Flash Size is **16MB** and
  Partition Scheme is **16M Flash (3MB APP/9.9MB FATFS)**.
- **Smoother, at 24 frames a second** (like the Mac). Set `FPS = 24` in `make_frames.py` and run it; the
  pictures double to about 4 MB. Then pick Partition Scheme **Custom** if your Arduino IDE lists it, so it
  uses `partitions.csv` (12 MB for the program).

## What it understands

`cube_link.py` sends one line at a time: `s <mood>` (his mood), `h <seconds>` (a heartbeat; with none for
a minute he goes back to idle, dimmed), `b <0-100>` (brightness). You can try them by hand in the Arduino
IDE's **Serial Monitor** (115200 baud, "Newline"): type `s done` and he celebrates.

Moods with pictures: idle, working, alert, done, night (dimmed), awake, letter, flag. The bridge's other
moods use the closest one.

## Next steps

- His usage colour (turning red near a limit), gags on a shake (the board has a motion sensor), and
  over Wi-Fi.
