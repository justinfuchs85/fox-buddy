#!/usr/bin/env python3
"""Draws Narmeset's moods as short JPEG loops for the prism cube and writes fox_cube/frames.h.

Run it after changing his drawings (characters/fox). Needs Python 3, Pillow and Playwright with Chromium:
    pip3 install pillow playwright && python3 -m playwright install chromium
    python3 cube/make_frames.py            # add --mirror if the cube shows him back to front
                                           # add --preview to also write cube/preview.png

He's drawn on black: the prism cube turns black into clear glass, so he floats.
The frames are stored as base64 text inside frames.h so the sketch needs no file system;
the board decodes one frame at a time (about 9 KB), so it doesn't need PSRAM either. At 12 frames a
second it all fits the usual 3 MB app space; at 24 it's about 4 MB, and the Arduino IDE needs
Partition Scheme: Custom so fox_cube/partitions.csv (12 MB for the app) is used.
"""
import argparse, asyncio, base64, io, pathlib
from PIL import Image, ImageOps
from playwright.async_api import async_playwright

HERE = pathlib.Path(__file__).resolve().parent
FPS = 12                      # frames a second on the cube (24 matches the Mac but needs Partition Scheme: Custom)
SIZE = 240                    # the ESP32-S3-LCD-1.3 is 240 x 240
# mood -> how many of his 24-a-second ticks to take. Long loops (working rotates through a minute of
# acts) are cut to a few seconds that loop cleanly enough.
CLIPS = {
    "idle": 48, "working": 72, "alert": 18, "done": 24, "night": 64,
    "awake": 40, "letter": 24, "flag": 24,
}

async def render(mirror):
    out = {}
    async with async_playwright() as p:
        b = await p.chromium.launch()
        pg = await b.new_page(viewport={"width": SIZE, "height": SIZE})
        await pg.goto((HERE / "export.html").as_uri())
        await pg.wait_for_function("window.frame && window.__character")
        for mood, ticks in CLIPS.items():
            n = min(ticks, await pg.evaluate(f"loopLen('{mood}')"))
            frames = []
            for t in range(0, n, 24 // FPS):
                url = await pg.evaluate(f"frame('{mood}', {t}, {SIZE})")
                im = Image.open(io.BytesIO(base64.b64decode(url.split(",", 1)[1]))).convert("RGB")
                if mirror: im = ImageOps.mirror(im)
                frames.append(im)
            out[mood] = frames
            print(f"{mood}: {len(frames)} frames")
        await b.close()
    return out

def jpeg(im):
    buf = io.BytesIO()
    im.save(buf, "JPEG", quality=82, subsampling=2)     # about 9 KB a frame
    return buf.getvalue()

def write_header(clips):
    blobs, table, clip_rows = [], [], []
    for mood, frames in clips.items():
        clip_rows.append((mood, len(table), len(frames)))
        for im in frames:
            b = base64.b64encode(jpeg(im)).decode()
            table.append((sum(len(x) for x in blobs), len(b)))
            blobs.append(b)
    text = "".join(blobs)
    lines = [f'  "{text[i:i + 120]}"' for i in range(0, len(text), 120)]
    h = ["// Made by cube/make_frames.py: Narmeset's moods as JPEG frames (base64). Don't edit by hand.",
         "#pragma once", "#include <stdint.h>", "",
         f"#define FRAME_SIZE {SIZE}", f"#define FRAME_FPS {FPS}", "",
         "struct Clip { const char *mood; uint16_t first, count; };",
         f"static const Clip CLIPS[] = {{", *[f'  {{"{m}", {a}, {n}}},' for m, a, n in clip_rows], "};",
         f"static const uint16_t CLIP_COUNT = {len(clip_rows)};", "",
         "struct FrameRef { uint32_t offset, length; };   // into FRAMES_B64",
         "static const FrameRef FRAMES[] = {", *[f"  {{{o}, {n}}}," for o, n in table], "};", "",
         "static const char FRAMES_B64[] =", *lines, ";", ""]
    path = HERE / "fox_cube" / "frames.h"
    path.write_text("\n".join(h))
    print(f"{len(table)} frames, {len(text) * 3 // 4 // 1024} KB of JPEG -> {path.relative_to(HERE.parent)}")

def preview(clips):
    rows = [fr[:: max(1, len(fr) // 6)][:6] for fr in clips.values()]
    sheet = Image.new("RGB", (6 * 128, len(rows) * 128), "black")
    for y, row in enumerate(rows):
        for x, im in enumerate(row):
            sheet.paste(im.resize((128, 128)), (x * 128, y * 128))
    sheet.save(HERE / "preview.png")

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--mirror", action="store_true", help="flip him left to right (for a prism that mirrors)")
    ap.add_argument("--preview", action="store_true", help="also write cube/preview.png")
    a = ap.parse_args()
    clips = asyncio.run(render(a.mirror))
    write_header(clips)
    if a.preview: preview(clips)
