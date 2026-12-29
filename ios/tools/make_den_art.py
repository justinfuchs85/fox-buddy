#!/usr/bin/env python3
"""Draws the things in Narmeset's den, each at four levels (0 low .. 3 full), as SVGs in the app's asset
catalog. One per vital: Energy is his food bowl, Rest his bed, Spirit his plant, Focus his desk.
Drawn like him: cream outlines (his "glow" line), warm fills, near-black details. Run after changing them:

    python3 ios/tools/make_den_art.py            # add --preview to write /tmp/den-art.html to look at
"""
import json, pathlib, sys

HERE = pathlib.Path(__file__).resolve().parent
ASSETS = HERE.parent / "App" / "Assets.xcassets"
CREAM, INK, DARK = "#FFF1DC", "#1E1714", "#3A2620"
W, H = 200, 160
LINE = f'stroke="{CREAM}" stroke-width="4" stroke-linejoin="round" stroke-linecap="round"'
THIN = f'stroke="{INK}" stroke-width="2" stroke-linecap="round" fill="none"'


def svg(body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}">{body}</svg>'


def shadow(cx=100, w=78):
    return f'<ellipse cx="{cx}" cy="150" rx="{w}" ry="7" fill="#000" opacity=".28"/>'


# ---- Energy: his food bowl ----
def bowl(level):
    kib = ["#C98B4A", "#B47436", "#D9A05E"]
    b = shadow(100, 70)
    pile = ""
    if level >= 1:   # kibble: a few, half, heaped
        rows = {1: [(78, 108), (122, 110)], 2: [(70, 106), (86, 102), (102, 104), (118, 101), (132, 106), (94, 96), (110, 95)],
                3: [(66, 104), (80, 98), (95, 92), (110, 90), (124, 95), (136, 102), (86, 86), (102, 82), (118, 84), (96, 74), (110, 72)]}[level]
        pile = "".join(f'<circle cx="{x}" cy="{y}" r="8" fill="{kib[i % 3]}" stroke="{INK}" stroke-width="1.6"/>' for i, (x, y) in enumerate(rows))
    apple = ""
    if level == 3:
        apple = (f'<path d="M100 44 C84 40 78 58 86 70 C92 79 98 76 102 74 C106 76 113 79 118 70 C125 57 116 40 102 44 Z" fill="#E5484D" {LINE}/>'
                 f'<path d="M102 44 C101 36 104 31 108 28" {THIN}/><path d="M104 36 C112 30 120 32 122 36 C114 40 108 39 104 36 Z" fill="#6FBF73" stroke="{INK}" stroke-width="1.6"/>'
                 f'<path d="M92 52 C90 56 90 60 92 63" stroke="#fff" stroke-width="3" stroke-linecap="round" fill="none" opacity=".7"/>')
    crumbs = "" if level else f'<circle cx="86" cy="113" r="2.5" fill="#C98B4A"/><circle cx="116" cy="115" r="2" fill="#C98B4A"/>'
    body = (f'<path d="M34 106 L48 142 Q100 156 152 142 L166 106 Z" fill="#5B8DD6" {LINE}/>'
            f'<path d="M48 124 Q100 136 152 124" stroke="#8FB4EA" stroke-width="5" fill="none" stroke-linecap="round"/>'
            f'<text x="100" y="146" font-family="Arial Rounded MT Bold, Arial, sans-serif" font-size="13" font-weight="700" text-anchor="middle" fill="{CREAM}">N</text>')
    rim = f'<ellipse cx="100" cy="106" rx="66" ry="14" fill="#3E6DB5" {LINE}/>'
    inside = f'<ellipse cx="100" cy="108" rx="56" ry="9" fill="#2B4F86"/>'
    return svg(b + body + rim + inside + crumbs + pile + apple)


# ---- Rest: his bed ----
def bed(level):
    b = shadow(100, 82)
    if level == 0:   # squashed flat, a lumpy rumple
        cushion = (f'<path d="M22 138 Q24 122 52 124 Q100 118 148 124 Q178 122 178 138 Q100 152 22 138 Z" fill="#7C5FB0" {LINE}/>'
                   f'<path d="M60 130 Q72 126 84 131 M112 128 Q126 124 138 130" {THIN}/>')
    else:
        lift = {1: 0, 2: 4, 3: 8}[level]
        cushion = (f'<path d="M18 132 Q16 {104 - lift} 48 {104 - lift} L152 {104 - lift} Q184 {104 - lift} 182 132 Q182 148 100 148 Q18 148 18 132 Z" fill="#7C5FB0" {LINE}/>'
                   f'<path d="M40 {120 - lift} Q100 {130 - lift} 160 {120 - lift}" stroke="#A58AD6" stroke-width="5" fill="none" stroke-linecap="round"/>')
    blanket = ""
    if level >= 2:
        blanket = (f'<path d="M96 110 Q130 98 166 108 L172 140 Q140 146 104 142 Z" fill="#3FA7A3" {LINE}/>'
                   f'<path d="M112 116 L118 138 M128 112 L134 140 M144 110 L150 140" stroke="#7FD1CC" stroke-width="3" stroke-linecap="round"/>')
    extras = ""
    if level == 3:
        extras = (f'<path d="M36 102 Q40 84 62 86 Q84 84 86 100 Q84 112 60 112 Q38 112 36 102 Z" fill="{CREAM}" stroke="{INK}" stroke-width="2"/>'
                  f'<path d="M150 40 A16 16 0 1 0 166 62 A12 12 0 1 1 150 40 Z" fill="#FFD23F" stroke="{INK}" stroke-width="1.6"/>'
                  f'<text x="120" y="70" font-family="Arial Rounded MT Bold, Arial, sans-serif" font-size="16" font-weight="700" fill="{CREAM}" opacity=".85">z</text>'
                  f'<text x="132" y="54" font-family="Arial Rounded MT Bold, Arial, sans-serif" font-size="12" font-weight="700" fill="{CREAM}" opacity=".7">z</text>')
    elif level == 1:
        extras = f'<path d="M40 112 Q46 100 64 102 Q80 102 82 110 Q80 118 62 118 Q42 118 40 112 Z" fill="#E8DCC8" stroke="{INK}" stroke-width="2"/>'
    return svg(b + cushion + blanket + extras)


# ---- Spirit: his plant ----
def plant(level):
    b = shadow(100, 50)
    pot = (f'<path d="M70 108 L78 148 L122 148 L130 108 Z" fill="#C8643B" {LINE}/>'
           f'<rect x="64" y="100" width="72" height="14" rx="5" fill="#D9784E" {LINE}/>')
    soil = '<ellipse cx="100" cy="101" rx="30" ry="4" fill="#4A2E22"/>'
    green, light = "#5DBB63", "#8EDB8E"
    def leaf(x, y, ang, size=1.0, colour=green):
        s = size
        return (f'<g transform="translate({x} {y}) rotate({ang}) scale({s})">'
                f'<path d="M0 0 C10 -16 32 -18 40 -8 C30 4 12 8 0 0 Z" fill="{colour}" stroke="{INK}" stroke-width="1.8"/>'
                f'<path d="M4 -1 C14 -6 24 -8 34 -8" stroke="{light if colour == green else "#C9A27A"}" stroke-width="1.6" fill="none" stroke-linecap="round"/></g>')
    if level == 0:   # wilting: a bent brown stem, leaves hanging
        stem = f'<path d="M100 100 C100 80 104 66 118 62 C128 60 132 70 128 80" stroke="#9C7A4E" stroke-width="5" fill="none" stroke-linecap="round"/>'
        leaves = leaf(126, 80, 100, 0.7, "#B38B5A") + leaf(102, 84, 150, 0.6, "#B38B5A")
        petal = '<path d="M84 146 C86 140 92 140 92 146" fill="#B38B5A" stroke="#1E1714" stroke-width="1.4"/>'
        return svg(b + stem + pot + soil + leaves + petal)
    heights = {1: 74, 2: 46, 3: 34}
    top = heights[level]
    stem = f'<path d="M100 100 C98 {top + 30} 102 {top + 12} 100 {top}" stroke="#3E8E4A" stroke-width="5" fill="none" stroke-linecap="round"/>'
    leaves = leaf(100, 84, -150, 0.6) + leaf(100, 84, -30, 0.6)
    if level >= 2:
        leaves += leaf(100, 66, -160, 0.75) + leaf(100, 60, -20, 0.75) + leaf(100, 44 if level == 3 else 50, -95, 0.55)
    flowers = ""
    if level == 3:
        def flower(x, y, c):
            petals = "".join(f'<ellipse cx="{x}" cy="{y - 9}" rx="6" ry="9" fill="{c}" stroke="{INK}" stroke-width="1.5" transform="rotate({a} {x} {y})"/>' for a in range(0, 360, 72))
            return petals + f'<circle cx="{x}" cy="{y}" r="5" fill="#FFD23F" stroke="{INK}" stroke-width="1.5"/>'
        flowers = flower(100, top - 2, "#FF8FA8") + flower(66, 62, "#FFB86B") + flower(134, 58, "#FF8FA8")
        stem += (f'<path d="M100 76 C86 72 74 70 66 62" stroke="#3E8E4A" stroke-width="4" fill="none" stroke-linecap="round"/>'
                 f'<path d="M100 70 C114 66 126 64 134 58" stroke="#3E8E4A" stroke-width="4" fill="none" stroke-linecap="round"/>')
    return svg(b + stem + leaves + flowers + pot + soil)


# ---- Focus: his desk ----
def desk(level):
    b = shadow(100, 86)
    wood, dark = "#A8693F", "#7E4B2B"
    table = (f'<rect x="26" y="96" width="148" height="12" rx="4" fill="{wood}" {LINE}/>'
             f'<path d="M38 108 L36 148 M162 108 L164 148" {LINE} fill="none"/>'
             f'<rect x="120" y="108" width="40" height="22" rx="3" fill="{dark}" {LINE}/>'
             f'<circle cx="140" cy="119" r="2.5" fill="{CREAM}"/>')
    def paper(x, y, ang, w=30, h=38):
        return (f'<g transform="rotate({ang} {x + w / 2} {y + h / 2})"><rect x="{x}" y="{y}" width="{w}" height="{h}" rx="2" fill="#F4EFE6" stroke="{INK}" stroke-width="1.8"/>'
                f'<path d="M{x + 6} {y + 10} h{w - 12} M{x + 6} {y + 17} h{w - 16} M{x + 6} {y + 24} h{w - 12}" stroke="#B9AE9F" stroke-width="1.6"/></g>')
    def mug(x, y, tipped=False):
        g = (f'<rect x="{x}" y="{y}" width="20" height="22" rx="4" fill="#E5484D" stroke="{INK}" stroke-width="1.8"/>'
             f'<path d="M{x + 20} {y + 6} q8 0 8 7 q0 7 -8 7" stroke="{INK}" stroke-width="1.8" fill="none"/>')
        return f'<g transform="rotate(90 {x + 10} {y + 11})">{g}</g>' if tipped else g
    if level == 0:   # a mess: papers everywhere, a tipped mug, crumpled balls
        stuff = (paper(40, 60, -18) + paper(66, 56, 14) + paper(52, 64, 32) + paper(120, 66, -28) +
                 mug(150, 74, tipped=True) + '<path d="M150 96 q14 2 18 10 q-10 4 -22 -2 z" fill="#7A4A2A" opacity=".8"/>' +
                 f'<circle cx="62" cy="142" r="7" fill="#F4EFE6" stroke="{INK}" stroke-width="1.6"/><circle cx="128" cy="144" r="6" fill="#F4EFE6" stroke="{INK}" stroke-width="1.6"/>' +
                 paper(84, 130, 70, 22, 26))
    elif level == 1:
        stuff = paper(46, 60, -10) + paper(58, 58, 8) + paper(124, 62, 22) + mug(96, 74)
    elif level == 2:
        stuff = paper(48, 60, 0) + paper(50, 57, 3) + mug(132, 74) + f'<path d="M92 92 L120 66" stroke="#FFD23F" stroke-width="5" stroke-linecap="round"/><path d="M120 66 l4 -4" stroke="{INK}" stroke-width="3" stroke-linecap="round"/>'
    else:            # tidy, with his lamp on
        stuff = (f'<defs><radialGradient id="glow"><stop offset="0" stop-color="#FFE7A0" stop-opacity=".75"/><stop offset="1" stop-color="#FFE7A0" stop-opacity="0"/></radialGradient></defs>'
                 f'<ellipse cx="128" cy="70" rx="44" ry="34" fill="url(#glow)"/>'
                 f'<path d="M156 96 L156 60 L142 46" {LINE} fill="none"/><path d="M122 46 L144 34 L152 50 Z" fill="#3FA7A3" {LINE}/>'
                 f'<circle cx="134" cy="52" r="4" fill="#FFF6D0"/>' +
                 paper(52, 60, 0) + paper(54, 57, 2) + mug(96, 74) +
                 f'<path d="M100 66 q3 -6 0 -12 M106 66 q3 -6 0 -12" stroke="{CREAM}" stroke-width="2" fill="none" opacity=".7" stroke-linecap="round"/>')
    return svg(b + table + stuff)


ART = {"bowl": bowl, "bed": bed, "plant": plant, "desk": desk}


def main():
    for name, draw in ART.items():
        for level in range(4):
            key = f"den-{name}-{level}"
            d = ASSETS / f"{key}.imageset"
            d.mkdir(parents=True, exist_ok=True)
            (d / f"{key}.svg").write_text(draw(level))
            (d / "Contents.json").write_text(json.dumps({
                "images": [{"filename": f"{key}.svg", "idiom": "universal"}],
                "info": {"author": "xcode", "version": 1},
                "properties": {"preserves-vector-representation": True}}, indent=2))
    (ASSETS / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2))
    if "--preview" in sys.argv:
        rows = "".join(f'<div>{"".join(ART[n](l) for l in range(4))}</div>' for n in ART)
        pathlib.Path("/tmp/den-art.html").write_text(f'<body style="margin:0;background:#16202a">{rows}</body>')
    print(f"{len(ART) * 4} drawings in {ASSETS.relative_to(HERE.parent.parent)}")


if __name__ == "__main__":
    main()
