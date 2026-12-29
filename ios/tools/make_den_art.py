#!/usr/bin/env python3
"""Draws the things in Narmeset's den, each at four levels (0 low .. 3 full), as SVGs in the app's asset
catalog. One per vital: Energy is his food bowl, Rest his bed, Spirit his plant, Focus his desk.

Drawn the Foxglove way, as pencil sketches: every line twice, slightly off, with a small bow and a little
overrun; sparse diagonal hatching instead of shading; chalk (cream) lines for the app's dark Fox-blue page;
and at most one filled shape per drawing, in coral. Seeded, so the same run gives the same drawings.

    python3 ios/tools/make_den_art.py            # add --preview to write /tmp/den-art.html to look at
"""
import json, math, pathlib, random, sys

HERE = pathlib.Path(__file__).resolve().parent
ASSETS = HERE.parent / "App" / "Assets.xcassets"
CHALK, CORAL = "#F4EDE2", "#FF7657"
W, H = 200, 160


class Pencil:
    def __init__(self, seed):
        self.r = random.Random(seed)
        self.out = []

    def _j(self, v=1.2):
        return self.r.uniform(-v, v)

    def line(self, a, b, weight=1.0, faint=False, twice=True):
        """A drawn line from a to b: overruns its ends a little and bows slightly."""
        (x1, y1), (x2, y2) = a, b
        L = math.hypot(x2 - x1, y2 - y1) or 1
        ux, uy = (x2 - x1) / L, (y2 - y1) / L
        for k in range(2 if twice else 1):
            o1, o2 = self.r.uniform(0.5, 3.5), self.r.uniform(0.5, 3.0)
            sx, sy = x1 - ux * o1 + self._j(0.6), y1 - uy * o1 + self._j(0.6)
            ex, ey = x2 + ux * o2 + self._j(0.6), y2 + uy * o2 + self._j(0.6)
            bow = self.r.uniform(-0.9, 0.9) * min(1.0, L / 60)
            mx, my = (sx + ex) / 2 - uy * bow, (sy + ey) / 2 + ux * bow
            op = self.r.uniform(0.18, 0.3) if faint else self.r.uniform(0.5, 0.88)
            w = (0.9 if faint else self.r.uniform(1.1, 1.7)) * weight
            self.out.append(f'<path d="M{sx:.1f},{sy:.1f} Q{mx:.1f},{my:.1f} {ex:.1f},{ey:.1f}" stroke-width="{w:.2f}" opacity="{op:.2f}"/>')

    def poly(self, pts, closed=True, **kw):
        for i in range(len(pts) - (0 if closed else 1)):
            self.line(pts[i], pts[(i + 1) % len(pts)], **kw)

    def curve(self, pts, weight=1.0):
        """A freehand curve through points, drawn twice."""
        for _ in range(2):
            q = [(x + self._j(0.9), y + self._j(0.9)) for x, y in pts]
            d = f"M{q[0][0]:.1f},{q[0][1]:.1f} " + " ".join(
                f"Q{q[i][0]:.1f},{q[i][1]:.1f} {(q[i][0] + q[i + 1][0]) / 2:.1f},{(q[i][1] + q[i + 1][1]) / 2:.1f}" for i in range(1, len(q) - 1))
            d += f" L{q[-1][0]:.1f},{q[-1][1]:.1f}"
            self.out.append(f'<path d="{d}" stroke-width="{self.r.uniform(1.1, 1.6) * weight:.2f}" opacity="{self.r.uniform(0.5, 0.85):.2f}"/>')

    def ellipse(self, cx, cy, rx, ry, weight=1.0):
        for _ in range(2):
            self.out.append(f'<ellipse cx="{cx + self._j(0.8):.1f}" cy="{cy + self._j(0.6):.1f}" rx="{rx + self._j(1):.1f}" '
                            f'ry="{ry + self._j(0.6):.1f}" stroke-width="{self.r.uniform(1.1, 1.6) * weight:.2f}" opacity="{self.r.uniform(0.5, 0.85):.2f}"/>')

    def hatch(self, x0, x1, ytop, ybot, gap=6, slant=8):
        """Sparse diagonal hatching across a band."""
        x = x0
        while x < x1:
            self.out.append(f'<path d="M{x + self._j(1):.1f},{ybot + self._j(1):.1f} L{x + slant + self._j(1):.1f},{ytop + self._j(1):.1f}" '
                            f'stroke-width="{self.r.uniform(0.7, 1.0):.2f}" opacity="{self.r.uniform(0.22, 0.4):.2f}"/>')
            x += gap + self._j(1.5)

    def ground(self, x0, x1, y=148):
        self.line((x0, y), (x1, y), faint=True)

    def svg(self, fill=""):
        lines = "".join(self.out)
        return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}">{fill}'
                f'<g fill="none" stroke="{CHALK}" stroke-linecap="round" stroke-linejoin="round">{lines}</g></svg>')


# ---- Energy: his food bowl ----
def bowl(level):
    p = Pencil(100 + level)
    p.ground(30, 170)
    p.ellipse(100, 104, 58, 13)                                     # the rim
    p.curve([(42, 106), (50, 136), (100, 146), (150, 136), (158, 106)])
    p.line((60, 140), (140, 140), faint=True)
    p.hatch(58, 140, 122, 138, gap=7)
    fill = ""
    if level == 1:
        for x, y in [(84, 106), (112, 108)]: p.ellipse(x, y, 6, 4)
        fill = f'<circle cx="98" cy="108" r="5" fill="{CORAL}"/>'
    elif level >= 2:
        top = 92 if level == 2 else 74
        mound = f'M60,104 Q78,{top} 100,{top - 4} Q122,{top} 140,104 Q100,112 60,104 Z'
        fill = f'<path d="{mound}" fill="{CORAL}"/>'
        p.curve([(58, 104), (78, top), (100, top - 4), (122, top), (142, 104)])
        for x, y in ([(80, 98), (100, 94), (118, 99)] if level == 2 else [(78, 94), (96, 84), (114, 86), (124, 96), (100, 74)]):
            p.ellipse(x, y, 5, 3.5, weight=0.8)
        if level == 3:                                              # an apple on top, lines only
            p.curve([(100, 74), (86, 66), (88, 48), (100, 52), (112, 48), (116, 66), (100, 74)])
            p.line((100, 52), (104, 40))
    else:
        p.line((82, 108), (86, 108), weight=0.8); p.line((116, 110), (119, 110), weight=0.8)   # crumbs
    return p.svg(fill)


# ---- Rest: his bed ----
def bed(level):
    p = Pencil(200 + level)
    p.ground(10, 190)
    h = {0: 10, 1: 18, 2: 26, 3: 32}[level]
    # the cushion: a long rounded box seen from the front-ish
    p.curve([(22, 140), (18, 140 - h), (34, 132 - h - 8), (100, 128 - h - 12), (166, 132 - h - 8), (182, 140 - h), (178, 140)])
    p.line((22, 140), (178, 140))
    p.curve([(36, 136 - h + 4), (100, 130 - h - 2), (164, 136 - h + 4)])          # the dip where he lies
    p.hatch(26, 172, 140 - h * 0.45, 140, gap=8)
    fill = ""
    if level == 0:
        p.curve([(60, 128), (80, 126), (100, 130)]); p.curve([(118, 127), (140, 125)])   # creases, flat
    if level == 1:
        p.curve([(70, 118), (84, 112), (98, 118)]); p.curve([(120, 116), (138, 112), (150, 118)])  # lumps
    if level >= 2:                                                  # a blanket over one end
        p.poly([(110, 102 - (level - 2) * 6), (176, 108 - (level - 2) * 6), (172, 140), (116, 140)], closed=False)
        for x in range(120, 170, 10): p.line((x, 110 - (level - 2) * 6), (x - 4, 138), weight=0.7)
    if level == 3:                                                  # a plump pillow, the coral thing
        fill = f'<path d="M34,96 Q58,82 86,92 Q90,106 82,112 Q56,118 34,110 Q28,102 34,96 Z" fill="{CORAL}"/>'
        p.curve([(33, 96), (58, 82), (87, 92), (90, 106), (82, 113), (56, 119), (33, 110), (33, 96)])
    return p.svg(fill)


# ---- Spirit: his plant ----
def plant(level):
    p = Pencil(300 + level)
    p.ground(50, 150)
    p.poly([(72, 104), (128, 104), (120, 146), (80, 146)])          # the pot
    p.line((68, 104), (132, 104)); p.line((70, 112), (130, 112))
    p.hatch(80, 120, 114, 144, gap=8)
    fill = ""
    if level == 0:                                                  # wilting: a stem bent over, a fallen leaf
        p.curve([(100, 104), (102, 84), (112, 76), (122, 82), (126, 94)])
        p.curve([(126, 94), (120, 102), (124, 110), (130, 100), (126, 94)])                  # a leaf hanging off it
        p.curve([(140, 146), (150, 140), (158, 146), (148, 148), (140, 146)])
    else:
        top = {1: 82, 2: 52, 3: 40}[level]
        p.curve([(100, 104), (98, (104 + top) / 2), (100, top)])
        leaves = {1: [(-1, 90)], 2: [(-1, 92), (1, 80), (-1, 68), (1, 58)], 3: [(-1, 92), (1, 82), (-1, 70), (1, 60), (-1, 50)]}[level]
        for side, y in leaves:
            tip = (100 + side * 26, y - 10)
            p.curve([(100, y), (100 + side * 10, y - 12), tip])
            p.curve([(100, y), (100 + side * 16, y - 2), tip])
        if level == 3:                                              # in bloom: the coral thing
            fill = "".join(f'<circle cx="{100 + 9 * math.cos(a):.1f}" cy="{30 + 9 * math.sin(a):.1f}" r="7" fill="{CORAL}"/>'
                           for a in [i * 2 * math.pi / 5 - math.pi / 2 for i in range(5)])
            p.ellipse(100, 30, 4, 4)
        elif level == 2:
            fill = f'<circle cx="100" cy="46" r="5" fill="{CORAL}"/>'          # a bud
    return p.svg(fill)


# ---- Focus: his desk ----
def desk(level):
    p = Pencil(400 + level)
    p.ground(10, 190)
    p.poly([(20, 92), (180, 92), (172, 102), (28, 102)])            # the top, a little in perspective
    for x in (34, 166): p.line((x, 102), (x, 148))
    p.poly([(120, 102), (162, 102), (162, 122), (120, 122)], closed=False)    # a drawer
    p.line((136, 112), (146, 112), weight=0.8)
    p.line((20, 92), (100, 40), faint=True); p.line((180, 92), (100, 40), faint=True)   # construction rays
    fill = ""
    if level == 0:                                                  # a mess: papers askew, a mug on its side
        p.poly([(40, 90), (72, 84), (76, 90), (44, 94)])
        p.poly([(60, 80), (88, 70), (94, 80), (64, 88)])
        p.poly([(104, 88), (124, 60), (132, 66), (112, 90)])
        p.ellipse(150, 86, 10, 6); p.line((140, 86), (160, 86))
        p.poly([(56, 148), (82, 140), (86, 148)], closed=False)    # one on the floor
    elif level == 1:                                                # cluttered
        p.poly([(42, 90), (76, 86), (78, 92), (44, 94)])
        p.poly([(52, 84), (84, 76), (88, 84), (56, 90)])
        p.poly([(128, 90), (128, 70), (146, 70), (146, 90)])        # a mug
        p.line((146, 76), (152, 80)); p.line((152, 80), (146, 86))
    else:                                                           # tidy: a square stack and a mug
        for i in range(3 if level == 2 else 4):
            p.poly([(44, 90 - i * 5), (82, 90 - i * 5), (82, 86 - i * 5), (44, 86 - i * 5)], closed=False, weight=0.8)
        p.poly([(132, 90), (132, 72), (148, 72), (148, 90)])
        p.line((148, 76), (154, 80)); p.line((154, 80), (148, 86))
        if level == 3:                                              # the lamp, its shade the coral thing
            p.line((104, 92), (114, 92)); p.line((109, 92), (100, 60)); p.line((100, 60), (112, 44))
            fill = f'<path d="M100,46 L124,34 L130,52 Z" fill="{CORAL}"/>'
            p.poly([(100, 46), (124, 34), (130, 52)])
            p.line((126, 54), (138, 82), faint=True); p.line((118, 56), (122, 84), faint=True)
    return p.svg(fill)


THINGS = {"bowl": bowl, "bed": bed, "plant": plant, "desk": desk}


# ---- His room, drawn in over time (one layer per piece, on the den's 393 x 290 plan) ----
RW, RH = 393, 290


def room_svg(p, fill=""):
    lines = "".join(p.out)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {RW} {RH}" width="{RW}" height="{RH}">{fill}'
            f'<g fill="none" stroke="{CHALK}" stroke-linecap="round" stroke-linejoin="round">{lines}</g></svg>')


def floorboards(p):
    p.line((4, 185), (389, 184), weight=0.8)                                          # a skirting board
    for y in (216, 246): p.line((0, y), (393, y + 1), faint=True)
    for y in (216, 246): p.line((0, y + 0.8), (393, y + 1.6), faint=True, twice=False)
    for x0, x1, y0, y1 in [(70, 52, 192, 216), (322, 340, 192, 216), (150, 144, 216, 246), (250, 258, 216, 246)]:
        p.line((x0, y0), (x1, y1), faint=True)


def frame(p):
    p.poly([(36, 20), (98, 20), (98, 72), (36, 72)])
    p.poly([(44, 28), (90, 28), (90, 64), (44, 64)], weight=0.7)


def rug(p):
    p.ellipse(198, 254, 88, 12, weight=0.8); p.ellipse(198, 254, 78, 9, weight=0.5)
    p.hatch(130, 260, 248, 260, gap=10, slant=5)


def curtains(p):
    p.line((278, 13), (366, 13))
    for x, side in ((284, -1), (360, 1)):
        p.curve([(x, 13), (x + side * 6, 50), (x - side * 2, 80), (x + side * 4, 104)])
        p.curve([(x + side * 8, 13), (x + side * 12, 56), (x + side * 7, 104)])
        p.line((x - side * 2, 104), (x + side * 8, 104))


def shelf(p):
    p.line((142, 62), (234, 62)); p.line((142, 66), (234, 66), weight=0.7)
    for x in (150, 226): p.line((x, 66), (x - 6, 76), weight=0.8)
    x = 152
    for w, h in [(7, 26), (6, 22), (9, 28), (6, 20), (8, 25), (7, 23)]:
        p.poly([(x, 62), (x, 62 - h), (x + w, 62 - h), (x + w, 62)], closed=False)
        x += w + 1
    p.line((x + 3, 62), (x + 13, 39))                                               # one leaning on the rest


def lamp(p):
    p.line((262, -4), (262, 30), weight=0.8)
    p.poly([(253, 30), (271, 30), (277, 42), (247, 42)])
    p.line((252, 46), (246, 62), faint=True); p.line((272, 46), (276, 58), faint=True)


def sill_plant(p):
    p.poly([(334, 94), (336, 84), (346, 84), (348, 94)], closed=False)
    p.curve([(341, 84), (339, 76), (334, 72)]); p.curve([(341, 83), (346, 75), (351, 73)])


def tree(p):
    p.line((306, 88), (307, 66), weight=0.8)
    p.curve([(297, 68), (296, 54), (306, 46), (316, 54), (316, 66), (306, 70), (297, 68)], weight=0.8)


def picture(p):
    p.curve([(46, 60), (58, 46), (66, 52), (76, 40), (88, 58)], weight=0.8)
    p.ellipse(56, 38, 5, 5, weight=0.7)


def scarf(p):
    p.line((112, 28), (124, 28)); p.curve([(118, 28), (118, 34), (114, 36)], weight=0.8)
    p.curve([(112, 36), (108, 60), (112, 88)]); p.curve([(122, 36), (126, 62), (122, 82)])
    p.line((112, 36), (122, 36))
    for y in (82, 86, 90): p.line((108, y), (116, y + 1), weight=0.6)


# ---- Today's find: small things, drawn on a 60 x 60 plan, sitting on y 54 ----
FW = 60


def find_svg(p):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {FW} {FW}" width="{FW}" height="{FW}">'
            f'<g fill="none" stroke="{CHALK}" stroke-linecap="round" stroke-linejoin="round">{"".join(p.out)}</g></svg>')


def f_sock(p):
    p.curve([(24, 10), (24, 36), (14, 44), (14, 52), (30, 54), (38, 44), (36, 10)]); p.line((24, 10), (36, 10))
    p.line((24, 16), (36, 16), weight=0.7)
def f_acorn(p):
    p.curve([(18, 30), (20, 48), (30, 54), (40, 48), (42, 30)]); p.curve([(16, 30), (30, 20), (44, 30), (16, 30)])
    p.line((30, 20), (32, 12)); p.hatch(18, 40, 24, 30, gap=5, slant=3)
def f_airplane(p):
    p.poly([(6, 44), (54, 26), (26, 54)]); p.line((54, 26), (24, 44)); p.line((24, 44), (26, 54))
def f_note(p):
    p.poly([(10, 54), (14, 26), (50, 28), (48, 54)])
    for y in (34, 40, 46): p.line((18, y), (42, y + 1), weight=0.6)
def f_tea(p):
    p.poly([(16, 30), (40, 30), (37, 54), (19, 54)], closed=False); p.line((15, 30), (41, 30))
    p.curve([(40, 36), (48, 38), (46, 46), (38, 48)]); p.curve([(24, 24), (22, 18), (26, 12)], weight=0.7); p.curve([(32, 24), (34, 17), (31, 10)], weight=0.7)
def f_pinecone(p):
    p.curve([(30, 12), (18, 26), (20, 44), (30, 54), (40, 44), (42, 26), (30, 12)])
    for y in (24, 32, 40, 48): p.line((22, y), (38, y - 4), weight=0.6); p.line((22, y - 4), (38, y), weight=0.6)
def f_letter(p):
    p.poly([(8, 54), (8, 30), (52, 30), (52, 54)]); p.line((8, 30), (30, 44)); p.line((52, 30), (30, 44))
def f_feather(p):
    p.curve([(14, 54), (24, 38), (40, 16), (48, 10)]); p.curve([(48, 10), (50, 26), (36, 42), (20, 48)])
    for k in range(4): p.line((26 + k * 5, 42 - k * 7), (34 + k * 5, 40 - k * 7), weight=0.5)
def f_duck(p):
    p.curve([(12, 42), (14, 54), (40, 54), (48, 42), (40, 38), (34, 38)]); p.ellipse(30, 30, 9, 8); p.poly([(38, 30), (46, 31), (38, 33)])
    p.line((12, 42), (20, 40))
def f_mitten(p):
    p.curve([(20, 54), (16, 30), (24, 14), (36, 14), (40, 30), (40, 54)]); p.curve([(16, 34), (8, 30), (10, 22), (18, 26)]); p.line((20, 48), (40, 48))
def f_postcard(p):
    p.poly([(6, 52), (10, 26), (54, 30), (52, 56)]); p.line((32, 30), (31, 54), weight=0.6)
    p.poly([(42, 32), (50, 33), (49, 40), (41, 39)], weight=0.6); p.curve([(12, 44), (18, 36), (24, 42)], weight=0.6)
def f_marble(p):
    p.ellipse(30, 44, 10, 10); p.curve([(24, 40), (30, 44), (34, 50)], weight=0.6)
def f_dandelion(p):
    p.curve([(30, 54), (28, 40), (30, 26)])
    for k in range(10):
        a = k * 2 * math.pi / 10; p.line((30, 20), (30 + 10 * math.cos(a), 20 + 10 * math.sin(a)), weight=0.5)
def f_crumple(p):
    p.curve([(16, 44), (14, 34), (22, 28), (32, 26), (42, 32), (44, 44), (36, 52), (22, 52), (16, 44)])
    p.line((22, 34), (30, 42), weight=0.6); p.line((34, 32), (28, 46), weight=0.6)
def f_key(p):
    p.ellipse(16, 44, 7, 7); p.line((23, 44), (54, 44)); p.line((46, 44), (46, 50)); p.line((52, 44), (52, 49))
def f_crane(p):
    p.poly([(8, 46), (30, 38), (52, 46), (30, 54)]); p.poly([(30, 38), (22, 14), (34, 40)], closed=False)
    p.line((52, 46), (56, 30)); p.line((56, 30), (60, 32))
def f_candle(p):
    p.poly([(24, 54), (24, 26), (36, 26), (36, 54)], closed=False); p.ellipse(30, 26, 6, 2)
    p.curve([(30, 24), (27, 18), (30, 10), (33, 18), (30, 24)], weight=0.8); p.ellipse(30, 55, 12, 2)
def f_ball(p):
    p.ellipse(30, 44, 10, 10); p.curve([(21, 38), (30, 44), (21, 50)], weight=0.6); p.curve([(39, 38), (30, 44), (39, 50)], weight=0.6)
def f_rain(p):
    for x, y in [(10, 10), (24, 18), (40, 8), (50, 24), (16, 34), (34, 32), (46, 44), (22, 50)]: p.line((x, y), (x - 3, y + 8), weight=0.7)
def f_moon(p):
    p.curve([(36, 10), (20, 16), (18, 36), (36, 46), (26, 34), (26, 20), (36, 10)])
    for x, y in [(12, 12), (48, 22), (44, 48)]: p.line((x - 2, y), (x + 2, y), weight=0.6); p.line((x, y - 2), (x, y + 2), weight=0.6)
def f_snow(p):
    for x, y in [(10, 10), (26, 6), (44, 14), (16, 28), (36, 26), (52, 36), (8, 46), (28, 44), (46, 52)]:
        p.line((x - 2, y), (x + 2, y), weight=0.6); p.line((x, y - 2), (x, y + 2), weight=0.6)


FINDS = {n[2:]: f for n, f in list(globals().items()) if n.startswith("f_") and callable(f)}


ROOM = {"floorboards": floorboards, "frame": frame, "rug": rug, "curtains": curtains, "shelf": shelf, "lamp": lamp,
        "sillPlant": sill_plant, "tree": tree, "picture": picture, "scarf": scarf}


def main():
    preview = []
    for name, draw in THINGS.items():
        for level in range(4):
            body = draw(level)
            d = ASSETS / f"den-{name}-{level}.imageset"
            d.mkdir(parents=True, exist_ok=True)
            (d / f"den-{name}-{level}.svg").write_text(body)
            (d / "Contents.json").write_text(json.dumps({
                "images": [{"filename": f"den-{name}-{level}.svg", "idiom": "universal"}],
                "info": {"author": "xcode", "version": 1},
                "properties": {"preserves-vector-representation": True}}, indent=2))
            preview.append(f'<figure><div>{body}</div><figcaption>{name} {level}</figcaption></figure>')
    layers = []
    for i, (name, draw) in enumerate(ROOM.items()):
        p = Pencil(500 + i); draw(p); body = room_svg(p)
        d = ASSETS / f"room-{name}.imageset"
        d.mkdir(parents=True, exist_ok=True)
        (d / f"room-{name}.svg").write_text(body)
        (d / "Contents.json").write_text(json.dumps({
            "images": [{"filename": f"room-{name}.svg", "idiom": "universal"}],
            "info": {"author": "xcode", "version": 1},
            "properties": {"preserves-vector-representation": True}}, indent=2))
        layers.append(body)
    finds = []
    for i, (name, draw) in enumerate(sorted(FINDS.items())):
        p = Pencil(700 + i); draw(p); body = find_svg(p)
        d = ASSETS / f"find-{name}.imageset"
        d.mkdir(parents=True, exist_ok=True)
        (d / f"find-{name}.svg").write_text(body)
        (d / "Contents.json").write_text(json.dumps({
            "images": [{"filename": f"find-{name}.svg", "idiom": "universal"}],
            "info": {"author": "xcode", "version": 1},
            "properties": {"preserves-vector-representation": True}}, indent=2))
        finds.append(f'<figure style="margin:0"><div style="width:90px">{body}</div><figcaption>{name}</figcaption></figure>')
    if "--preview" in sys.argv:
        pathlib.Path("/tmp/finds.html").write_text('<body style="background:#0A2939;color:#F4EDE2;font:12px system-ui;display:grid;grid-template-columns:repeat(7,96px);gap:10px;padding:16px">' + "".join(finds))
        pathlib.Path("/tmp/room-layers.html").write_text(
            '<body style="margin:0;background:#0A2939"><div style="position:relative;width:393px;height:290px">'
            + "".join(f'<div style="position:absolute;inset:0">{b}</div>' for b in layers) + "</div>")
        pathlib.Path("/tmp/den-art.html").write_text(
            '<body style="background:#0A2939;color:#F4EDE2;font:13px system-ui;display:grid;'
            'grid-template-columns:repeat(4,220px);gap:12px;padding:20px">' + "".join(preview))


if __name__ == "__main__":
    main()
