#!/usr/bin/env python3
"""Makes cube/fox_cube/font.h: the lettering and weather icons the Fox Cube draws over his sleeping corner
(the clock and the weather). Smooth edges: each pixel is 16 levels of see-through (4 bits), blended onto
the picture on the cube. Only needs running after changing the fonts or icons here:

    python3 cube/make_font.py [path/to/InterDisplay-Light.otf path/to/Inter-Medium.otf]

Inter (and Inter Display) is by Rasmus Andersson, under the SIL Open Font License; it's free to embed.
"""
import pathlib, subprocess, sys
from PIL import Image, ImageDraw, ImageFont

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE / "fox_cube" / "font.h"
DEGREE = 127                                     # the ° sign is stored as character 127 ("\x7f" on the cube)


def find(name):
    return subprocess.run(["fc-match", "-f", "%{file}", name], capture_output=True, text=True).stdout.strip()


def glyphs_from_font(path, size, chars):
    font = ImageFont.truetype(path, size)
    ascent, _ = font.getmetrics()
    out = []
    for code in chars:
        ch = "°" if code == DEGREE else chr(code)
        box = font.getbbox(ch)                   # relative to the top of the line (ascent above the baseline)
        adv = round(font.getlength(ch))
        if box[2] <= box[0] or box[3] <= box[1]:
            out.append((code, 0, 0, 0, 0, adv, b"")); continue
        im = Image.new("L", (box[2] - box[0], box[3] - box[1]), 0)
        ImageDraw.Draw(im).text((-box[0], -box[1]), ch, font=font, fill=255)
        out.append((code, im.width, im.height, box[0], ascent - box[1], adv, im.tobytes()))
    return out, ascent


def icon(name, size=26):
    """The weather icons, drawn big and shrunk for smooth edges."""
    S = size * 4
    im = Image.new("L", (S, S), 0); d = ImageDraw.Draw(im)
    def cloud(dx=0, dy=0, k=1.0):
        c = lambda x, y, r: d.ellipse((dx + x * k - r * k, dy + y * k - r * k, dx + x * k + r * k, dy + y * k + r * k), fill=255)
        c(38, 62, 20); c(58, 50, 26); c(78, 64, 18)
        d.rectangle((dx + 38 * k, dy + 62 * k, dx + 78 * k, dy + 82 * k), fill=255)
    def sun(cx, cy, r, rays=True):
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=255)
        if rays:
            import math
            for i in range(8):
                a = i * math.pi / 4
                d.line((cx + math.cos(a) * (r + 7), cy + math.sin(a) * (r + 7), cx + math.cos(a) * (r + 17), cy + math.sin(a) * (r + 17)), fill=255, width=7)
    def moon(cx, cy, r):
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=255)
        d.ellipse((cx - r + r * 0.55, cy - r - r * 0.25, cx + r + r * 0.55, cy + r - r * 0.25), fill=0)
    def drops(kind):
        for i, x in enumerate((40, 58, 76)):
            if kind == "rain": d.line((x, 88, x - 6, 102), fill=255, width=6)
            elif kind == "snow": d.ellipse((x - 5, 90 + (i % 2) * 5, x + 5, 100 + (i % 2) * 5), fill=255)
    if name == "sun": sun(52, 52, 18)
    elif name == "moon": moon(52, 52, 30)
    elif name in ("partsun", "partmoon"):
        if name == "partsun": sun(66, 36, 14); cloud(-4, 12, 0.9)
        else: moon(76, 30, 20); cloud(-10, 20, 0.85)
    elif name == "cloud": cloud(-6, -6)
    elif name == "fog":
        for y in (34, 52, 70): d.rounded_rectangle((14, y, 90, y + 9), 4, fill=255)
    elif name in ("rain", "snow"): cloud(-6, -14); drops(name)
    elif name == "storm":
        cloud(-6, -14); d.polygon([(56, 70), (42, 96), (54, 96), (46, 116), (70, 86), (57, 86), (66, 70)], fill=255)
    im = im.resize((size, size), Image.LANCZOS)
    return im


ICONS = ["sun", "moon", "partsun", "partmoon", "cloud", "fog", "rain", "snow", "storm"]   # 'a', 'b', ...


def icon_glyphs(size=26):
    out = []
    for k, name in enumerate(ICONS):
        im = icon(name, size)
        out.append((ord("a") + k, im.width, im.height, 0, size - 4, size + 4, im.tobytes()))
    return out, size - 4


def pack4(raw):
    q = [min(15, (v + 8) // 17) for v in raw]
    if len(q) % 2: q.append(0)
    return bytes((q[i] << 4) | q[i + 1] for i in range(0, len(q), 2))


def emit(name, glyphs, ascent):
    first, last = glyphs[0][0], glyphs[-1][0]
    table, bits = {}, bytearray()
    for code, w, h, left, top, adv, raw in glyphs:
        table[code] = (len(bits), w, h, left, top, adv)
        bits += pack4(raw)
    rows = []
    for code in range(first, last + 1):
        off, w, h, left, top, adv = table.get(code, (0, 0, 0, 0, 0, 0))
        rows.append(f"  {{{off}, {w}, {h}, {left}, {top}, {adv}}},  // {code}")
    hexes = ", ".join(f"0x{b:02x}" for b in bits)
    return (f"static const uint8_t {name}_BITS[] = {{{hexes}}};\n"
            f"static const FoxGlyph {name}_GLYPHS[] = {{\n" + "\n".join(rows) + "\n};\n"
            f"static const FoxFont {name} = {{{name}_GLYPHS, {name}_BITS, {first}, {last - first + 1}, {ascent}}};\n\n")


def main():
    big_path = sys.argv[1] if len(sys.argv) > 1 else find("Inter Display:style=Light")
    small_path = sys.argv[2] if len(sys.argv) > 2 else find("Inter:style=Medium")
    big, big_ascent = glyphs_from_font(big_path, 58, [ord(c) for c in " 0123456789:"])
    small, small_ascent = glyphs_from_font(small_path, 19, list(range(32, 127)) + [DEGREE])
    icons, icon_ascent = icon_glyphs()
    big.sort(); small.sort()
    text = ("// Made by cube/make_font.py: the clock's and the weather's lettering, and the weather icons.\n"
            "// Inter by Rasmus Andersson, SIL Open Font License 1.1. Each pixel: 4 bits of coverage.\n"
            "#pragma once\n#include <stdint.h>\n"
            "struct FoxGlyph { uint32_t offset; uint8_t w, h; int8_t left; uint8_t top, advance; };   // top: rows above the baseline\n"
            "struct FoxFont { const FoxGlyph *glyphs; const uint8_t *bits; uint8_t first, count, ascent; };\n\n"
            + emit("FONT_CLOCK", big, big_ascent) + emit("FONT_SMALL", small, small_ascent) + emit("FONT_ICONS", icons, icon_ascent))
    OUT.write_text(text)
    print(f"{OUT.relative_to(HERE.parent)}: {OUT.stat().st_size // 1024} KB of source")


if __name__ == "__main__":
    main()
