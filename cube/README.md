# Fox Cube

Narmeset on a little desk display: a **Waveshare ESP32-S3-LCD-1.3** (240 × 240), ideally in its prism
cube, plugged into the Mac with USB. He plays what the desktop fox plays, at 12 frames a second: every
mood (working, the letter for an email, the boombox with music, the meeting, the 3D printer...), every gag,
stretches, waking up, and a phone buzzing for a message, a parcel for a download, a flash for a screenshot.
No speech bubbles: just him.

```
the desktop fox ──(what he's playing)──> Fox Buddy's helper ──(USB)──> the cube
```

What's here:

| File | What it is |
|---|---|
| `fox_cube/fox_cube.ino` | The cube's program (Arduino). Small: his animations aren't in it. |
| `frames.bin` | All his animations (about 9 MB), made by `make_frames.py`. Already made: you don't need to run it. |
| `flash.sh` (with `flash.py`) | Puts the program and the animations on the cube (the Arduino IDE's Upload button tends to fail on this board). |
| `cube_link.py` | Setup checks (`--doctor`, `--orient`, `--nudge`), and the link for when Fox Buddy can't drive the cube himself. |
| `make_frames.py`, `export.html` | Redraw `frames.bin` after changing his drawings. |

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
   - Partition Scheme: **16M Flash (3MB APP/9.9MB FATFS)** (his animations go in the 9.9 MB part)
   - PSRAM: **OPI PSRAM** (not required, harmless)
4. **Sketch › Export Compiled Binary.** This only builds the program (under a minute).
5. Quit the Arduino IDE (it can hold on to the cube's port).
6. In Terminal, from the fox-buddy folder: `bash cube/flash.sh`. It sends the program, then his animations
   (`frames.bin`, about 9 MB, in 18 pieces), in small paced bursts; the first run also sets up Espressif's
   flashing tool. The program takes a minute; the animations 5 to 25 minutes the first time, depending on
   how fast the cube's USB copes (it slows down by itself when something doesn't get through).
   - If it stops partway, run it again: pieces already on the cube are skipped.
   - Once Wi-Fi's set up (section 4), the animations go over Wi-Fi instead whenever the cube and the Mac
     are on the same network: under a minute, and nothing to quit first. The program still needs the cable.
   - Later, `bash cube/flash.sh program` sends just the program (after a new export) and
     `bash cube/flash.sh frames` just the animations (after they're redrawn; only changed pieces go).

Why not the Upload button: the board's USB goes through a CH343 chip that, with macOS's built-in driver,
drops data during a normal upload ("No more data to read from the serial port"). The original desk-buddy
project hit the same thing on this board and paced its uploads; `flash.sh` does the same.

He should appear and wake up (replug if he doesn't). With nothing telling him otherwise, he settles into a
dimmer idle after a minute. If the screen says **No animations yet**, the program's on but `frames.bin`
isn't: `bash cube/flash.sh frames`.

If `flash.sh` can't connect: unplug the cube, hold **BOOT**, plug it back in, let go, and run it again.

## 3. Connect him to Fox Buddy

Nothing to do, from Fox Buddy 1.1.15: plug the cube in and within a few seconds Fox Buddy finds it and
it follows along. From 1.1.17 it plays exactly what the desktop fox plays; before that, just his moods. (Fox Buddy's helper looks for USB devices that answer like a Fox Cube; anything else
plugged in is left alone.) `python3 cube/cube_link.py --doctor` tells you whether it's connected.

On an older Fox Buddy, or with Just the Fox (no helper), run the link yourself and leave the window open:

```
python3 cube/cube_link.py
```

## 4. Wi-Fi (optional): no cable to the Mac

The cube can talk to Fox Buddy over Wi-Fi instead, so it only needs power (any USB charger) and can sit
anywhere. It needs Fox Buddy 1.1.18 or later.

1. Plug it into the Mac. (The first time, this also pairs it: the cube gives Fox Buddy a secret token, and
   over Wi-Fi it only listens to a Mac that has it.)
2. Right-click the fox › **Fox Cube › Wi-Fi › Add a Wi-Fi Network…** and type the network's name and password.
   It remembers up to four (home, your phone's hotspot…) and joins whichever it can see.
3. Unplug it from the Mac and plug it into a charger. Within about 15 seconds the menu says **On Wi-Fi**.

Good to know:
- **2.4 GHz only.** For an iPhone hotspot, turn on **Maximize Compatibility** (Settings › Personal Hotspot).
- The Mac has to be on the same network. Office Wi-Fi often stops devices from seeing each other, so a
  phone hotspot is the reliable option at work.
- The password goes to the cube over the cable and is stored only on the cube. **Forget Its Wi-Fi
  Networks** wipes them.
- On the network it's `foxcube.local`, port 4211. Network setup and the token are USB-only.
- `bash cube/flash.sh frames` sends new animations over Wi-Fi when it can (`USB=1` forces the cable).

## His sleeping corner: the clock and the weather

While he's asleep (idle or night) he curls up at half size at the bottom, with the time above him and the
weather (or the date) underneath. Fox Buddy sends both: the time every ten minutes (the cube keeps it
going in between), and the weather from [Open-Meteo](https://open-meteo.com) every 15 minutes, for the town
set in **Fox Cube › While He Sleeps › Weather Location…**. Turn either off in the same menu. Needs the cube's program from
December 15, 2026 or later.

The lettering is Inter (SIL Open Font License), turned into `fox_cube/font.h` by `make_font.py`, with the
weather icons drawn in the same script.

## If something looks off

- **The screen stays dark.** Check the backlight pin: `PIN_LCD_BL` near the top of `fox_cube.ino` is 20;
  some board revisions use 4.
- **Colours look wrong** (blue fox, or a negative). Change `true /* IPS */` to `false` in the line that
  starts `Arduino_GFX *gfx`.
- **He's upside down, back to front or off-centre, or too bright.** With Fox Buddy running, right-click the
  fox › **Fox Cube › Turn & Centre** (Turn Around, Turn a Quarter, Mirror Left to Right, the Nudge items)
  and **Fox Cube › Brightness**.
  The cube remembers each one, so there's nothing to rebuild. Without Fox Buddy: `python3 cube/cube_link.py
  --orient` and `--nudge` do the same from the Terminal.
- **Flashing says the port is busy.** Right-click › Fox Cube › switch off **Use the Cube** first (flash.sh
  also pauses Fox Buddy's helper by itself), and switch it back on afterwards.
- **"frames.bin doesn't fit"** or **"Sketch too big"**. Check Flash Size is **16MB** and Partition
  Scheme is **16M Flash (3MB APP/9.9MB FATFS)**.

## What it understands

One line at a time: `s <mood>` (a mood, round and round), `e <clip>` (a clip once, then back to the mood),
`h <seconds>` (a heartbeat; with none for a minute he goes back to idle, dimmed), `t <unix> <offset> <24h>`
and `w <temp> <icon> <high> <low>` (his sleeping corner; `t off`, `w off`), `m <song in hex>` (scrolls under his
boombox; `m off`), `b <10-100>`
(brightness), `orient <r> <m>`, `nudge <dx> <dy>`, and `?`. You can try them by hand in the Arduino IDE's
**Serial Monitor** (115200 baud, "Newline"): type `s done` and he celebrates, `e tap_disco` and he dances.

Moods: idle, working, alert, done, waiting, longhaul, night (dimmed), meeting, awake, letter, flag,
boombox, hop, printdone, printfail. Working and longhaul are a few seconds of each of the desktop's three work
acts (accountant, typewriter, mad scientist) back to back, at 8 frames a second; each animation in
`frames.bin` can carry its own speed. Clips: the 14 gags (`tap_pounce` … `tap_dubstep`), `tap_prep`,
`tap_startle`, `stretch`, `pounce`, `hello`, `oops`, the three fidgets, `wake`, and `x_phone`, `x_parcel`,
`x_flash`. The desktop asks for its own names (`tap_disco_working`); the cube drops the mood off the end.

## Next steps

- His usage colour (turning red near a limit), gags on a shake (the board has a motion sensor), the
  lantern and coffee mug, and program updates over Wi-Fi.
