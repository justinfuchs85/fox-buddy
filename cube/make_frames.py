#!/usr/bin/env python3
"""Draws all of Narmeset's animations as JPEG frames for the prism cube and writes cube/frames.bin.

Run it after changing his drawings (characters/fox). Needs Python 3, Pillow and Playwright with Chromium:
    pip3 install pillow playwright && python3 -m playwright install chromium
    python3 cube/make_frames.py            # add --preview to also write cube/preview.png

He's drawn on black: the prism cube turns black into clear glass, so he floats.
frames.bin goes in the board's data area (bash cube/flash.sh writes it there), not in the program, so
there's room for everything the desktop fox plays: his moods (loops), and the one-off clips (gags,
stretches, waking up, and the app's little extras: a message buzzing on a phone, a download dropping in,
a screenshot's flash). The program reads one frame at a time (a few KB), so it needs no PSRAM.

frames.bin, all little-endian:
  "FOXF", u16 version (1), u16 fps, u16 size, u16 clip count, u32 frame count
  per clip:  char name[24] (zero-padded), u8 kind (0 a loop, 1 plays once), u8 fps (0: the file's), 2 bytes padding,
             u32 first, u32 count
  per frame: u32 offset (from the start of the file), u32 length
  then the JPEGs.
"""
import argparse, asyncio, base64, io, pathlib, struct

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE / "frames.bin"
FPS = 12                      # frames a second on the cube (the Mac draws 24)
SIZE = 240                    # the ESP32-S3-LCD-1.3 is 240 x 240
QUALITY = 75                  # about 7 KB a frame; frames.bin must fit the 9.9 MB data area
# mood -> how many of his 24-a-second ticks to take.
LOOPS = {
    "idle": 48, "working": 0, "alert": 18, "done": 24, "waiting": 18, "longhaul": 0, "night": 64,
    "meeting": 18, "awake": 40, "letter": 24, "flag": 24, "boombox": 32, "hop": 8, "printdone": 24,
    "printfail": 66,
}
# Working (and the frazzled long haul) rotate through three acts over about a minute on the desktop:
# the accountant, the typewriter, the mad scientist, with a puff of smoke between them. A minute of each
# wouldn't fit, so the cube gets this many seconds from the start of each act, poofs included.
# They're mostly held poses, so they play at SLICE_FPS, which leaves room for longer slices.
SLICES = {"working": 5, "longhaul": 2}
SLICE_FPS = 8
# name on the cube -> the desktop clip it's drawn from. Gags and stretches come in a version per mood on
# the desktop; the cube has the idle one of each (it asks for "tap_disco" when the Mac plays "tap_disco_working").
GAGS = ["pounce", "tailchase", "sneeze", "howl", "zoomies", "hiccup", "leaf", "boop", "yawn", "peekaboo",
        "disco", "floss", "dab", "dubstep"]
EVENTS = {**{f"tap_{g}": f"tap_{g}_idle" for g in GAGS},
          "tap_prep": "tap_prep_idle", "tap_startle": "tap_startle_night", "stretch": "stretch_idle",
          "pounce": "pounce_idle", "hello": "hello", "oops": "oops", "fidget_toss": "fidget_toss",
          "fidget_twitch": "fidget_twitch", "fidget_bubble": "fidget_bubble", "wake": "wake_idle"}
# the app's extras, drawn over him idling: name -> (extra, ticks)
EXTRAS = {"x_phone": ("phone", 60), "x_parcel": ("parcel", 60), "x_flash": ("flash", 18)}

def png(url, im_list):
    from PIL import Image
    im_list.append(Image.open(io.BytesIO(base64.b64decode(url.split(",", 1)[1]))).convert("RGB"))

async def render():
    from playwright.async_api import async_playwright
    out = {}                  # name -> (kind, frames)
    step = 24 // FPS
    async with async_playwright() as p:
        b = await p.chromium.launch()
        pg = await b.new_page(viewport={"width": SIZE, "height": SIZE})
        await pg.goto((HERE / "export.html").as_uri())
        await pg.wait_for_function("window.frame && window.__character")
        for mood, ticks in LOOPS.items():
            if mood in SLICES:
                per, want = SLICES[mood] * 24, []
                for poof, act in await pg.evaluate(f"window.__character.ACT_TICKS['{mood}']"):
                    want += range(poof, act + per)
            else:
                want = range(min(ticks, await pg.evaluate(f"loopLen('{mood}')")))
            if not want: print(f"{mood}: not drawn, skipped"); continue
            frames, every = [], 24 // (SLICE_FPS if mood in SLICES else FPS)
            for t in list(want)[::every]: png(await pg.evaluate(f"frame('{mood}', {t}, {SIZE})"), frames)
            out[mood] = (0, frames, SLICE_FPS if mood in SLICES else 0)
        for name, src in EVENTS.items():
            if not await pg.evaluate(f"hasClip('{src}')"): print(f"{name}: no clip {src}, skipped"); continue
            n, frames = await pg.evaluate(f"clipLen('{src}')"), []
            for t in range(0, n, step): png(await pg.evaluate(f"clipFrame('{src}', {t}, {SIZE})"), frames)
            out[name] = (1, frames, 0)
        for name, (extra, n) in EXTRAS.items():
            frames = []
            for t in range(0, n, step): png(await pg.evaluate(f"frame('idle', {t}, {SIZE}, '{extra}')"), frames)
            out[name] = (1, frames, 0)
        await b.close()
    for name, (kind, frames, fps) in out.items():
        print(f"{name}: {len(frames)} frames{' (once)' if kind else ''}{f' at {fps} a second' if fps else ''}")
    return out

def jpeg(im):
    buf = io.BytesIO()
    im.save(buf, "JPEG", quality=QUALITY, subsampling=2, optimize=True)
    return buf.getvalue()

def pack(clips):
    """clips: name -> (kind, [JPEG bytes]) or (kind, [JPEG bytes], fps); returns frames.bin's bytes."""
    clips = {n: (c + (0,))[:3] for n, c in clips.items()}
    names = list(clips)
    total = sum(len(c[1]) for c in clips.values())
    head = struct.pack("<4sHHHHI", b"FOXF", 1, FPS, SIZE, len(names), total)
    table_end = len(head) + 36 * len(names) + 8 * total
    clip_rows, frame_rows, data, first, at, where = [], [], [], 0, table_end, {}
    for name in names:
        kind, frames, fps = clips[name]
        assert len(name.encode()) < 24, name
        clip_rows.append(struct.pack("<24sBB2xII", name.encode(), kind, fps, first, len(frames)))
        for j in frames:
            if j not in where:                       # a frame that's appeared before (a held pose) is stored once
                where[j] = at; data.append(j); at += len(j)
            frame_rows.append(struct.pack("<II", where[j], len(j)))
        first += len(frames)
    return head + b"".join(clip_rows) + b"".join(frame_rows) + b"".join(data)

def unpack(blob):
    """frames.bin -> {name: (kind, [JPEG bytes], fps)} (for the tests and --check)."""
    magic, ver, fps, size, nclips, nframes = struct.unpack_from("<4sHHHHI", blob)
    assert magic == b"FOXF" and ver == 1
    at, clips, refs = 16, [], []
    for _ in range(nclips):
        name, kind, cfps, first, count = struct.unpack_from("<24sBB2xII", blob, at); at += 36
        clips.append((name.rstrip(b"\0").decode(), kind, cfps, first, count))
    for _ in range(nframes):
        refs.append(struct.unpack_from("<II", blob, at)); at += 8
    return {n: (k, [blob[o:o + l] for o, l in refs[f:f + c]], cf) for n, k, cf, f, c in clips}

def preview(clips):
    from PIL import Image
    rows = [c[1][:: max(1, len(c[1]) // 6)][:6] for c in clips.values()]
    sheet = Image.new("RGB", (6 * 128, len(rows) * 128), "black")
    for y, row in enumerate(rows):
        for x, im in enumerate(row):
            sheet.paste(im.resize((128, 128)), (x * 128, y * 128))
    sheet.save(HERE / "preview.png")

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview", action="store_true", help="also write cube/preview.png")
    a = ap.parse_args()
    clips = asyncio.run(render())
    if a.preview: preview(clips)
    blob = pack({n: (k, [jpeg(im) for im in fr], f) for n, (k, fr, f) in clips.items()})
    OUT.write_bytes(blob)
    print(f"{sum(len(c[1]) for c in clips.values())} frames in {len(clips)} animations, {len(blob) // 1024} KB -> {OUT.relative_to(HERE.parent)}")
