#!/usr/bin/env python3
"""Draws the extra avatars into design/avatars.json (run from the repo root).

Every avatar has the same sprite names and sizes as the spider in sprites.json, so all the
reactions work with any of them. Body pixels use L, R, D, V (light to dark): the app recolors those.
"""
import json, math

INK = {"K": "#0b0b10", "W": "#f4f6ff", "C": "#cad2fa", "B": "#51def6", "Y": "#fff1dc", "P": "#ff8fa8", "O": "#ffb23e"}
AVATARS = [
    # id, name, L, R, D, V
    ("cat", "Cat", "#ffc27a", "#f59a3e", "#c96d23", "#7d3d17"),
    ("bat", "Bat", "#a58bf0", "#7a5bd0", "#553a9c", "#33225f"),
    ("ghost", "Ghost", "#ffffff", "#e9ebff", "#bcc3ee", "#7f88c4"),
    ("frog", "Frog", "#a8e86a", "#6cc644", "#3f9136", "#225a2a"),
    ("octo", "Octopus", "#ff9fc4", "#f56a9e", "#c23f78", "#74234c"),
]


class Grid:
    def __init__(self, n):
        self.n = n
        self.g = [["."] * n for _ in range(n)]

    def put(self, x, y, ch):
        x, y = int(x), int(y)
        if 0 <= x < self.n and 0 <= y < self.n:
            self.g[y][x] = ch

    def ell(self, cx, cy, rx, ry, ch, only=None):
        for y in range(self.n):
            for x in range(self.n):
                if ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1 and (only is None or self.g[y][x] in only):
                    self.g[y][x] = ch

    def poly(self, pts, ch):
        for y in range(self.n):
            for x in range(self.n):
                inside = False
                for i in range(len(pts)):
                    (x1, y1), (x2, y2) = pts[i], pts[i - 1]
                    if (y1 > y) != (y2 > y) and x < (x2 - x1) * (y - y1) / (y2 - y1) + x1:
                        inside = not inside
                if inside:
                    self.g[y][x] = ch

    def mirror(self, pts):
        return [(self.n - 1 - x, y) for x, y in pts]

    def shade(self, cx, cy, rx, ry):
        """Highlight at the top, shadow along the lower right."""
        for y in range(self.n):
            for x in range(self.n):
                if self.g[y][x] != "R":
                    continue
                if ((x - cx + rx * .16) / rx) ** 2 + ((y - cy + ry * .16) / ry) ** 2 > 1:
                    self.g[y][x] = "D"
        self.ell(cx - rx * .15, cy - ry * .62, rx * .42, ry * .2, "L", "R")

    def outline(self):
        out = [r[:] for r in self.g]
        for y in range(self.n):
            for x in range(self.n):
                if self.g[y][x] == ".":
                    near = [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)]
                    if any(0 <= a < self.n and 0 <= b < self.n and self.g[b][a] != "." for a, b in near):
                        out[y][x] = "K"
        self.g = out

    def rim(self, rows):
        """The same cyan edge light the spider has on its right side."""
        for y in rows:
            xs = [x for x in range(self.n) if self.g[y][x] != "."]
            if xs and self.g[y][max(xs)] == "K" and max(xs) > self.n * .7:
                self.g[y][max(xs)] = "B"

    def rows(self, dy=0, flip=False):
        g = self.g[::-1] if flip else self.g
        blank = ["."] * self.n
        if dy < 0: g = g[-dy:] + [blank] * -dy
        if dy > 0: g = [blank] * dy + g[:-dy]
        return ["".join(r) for r in g]


def eye(g, x, y, kind, big, left):
    """x, y is the middle of the eye."""
    if big:
        if kind == "open":
            g.ell(x, y, 2.3, 3.2, "K"); [g.put(x + a, y + b, "W") for a, b in ((-1, -2), (0, -2), (-1, -1), (0, -1), (1, 2))]
        elif kind == "wide":
            g.ell(x, y, 3.4, 3.9, "K"); g.ell(x, y, 2.5, 3.0, "W"); g.ell(x, y, 1.1, 1.1, "K")
        elif kind == "happy":
            [g.put(x + a, y + b, "K") for a, b in ((-3, 1), (-2, 0), (-1, -1), (0, -1), (1, -1), (2, 0), (3, 1), (-2, 1), (-1, 0), (0, 0), (1, 0), (2, 1))]
        elif kind == "shut":
            [g.put(x + a, y + b, "K") for a, b in ((-3, 0), (-2, 1), (-1, 1), (0, 1), (1, 1), (2, 1), (3, 0))]
    else:
        if kind == "open":
            for a in (0, 1):
                for b in (-1, 0, 1): g.put(x + a, y + b, "K")
            g.put(x, y - 1, "W")
        elif kind == "wide":
            for a in (-1, 0, 1, 2):
                for b in (-2, -1, 0, 1): g.put(x + a, y + b, "W")
            for a in (0, 1): g.put(x + a, y, "K"); g.put(x + a, y - 1, "K")
        elif kind == "happy":
            [g.put(x + a, y + b, "K") for a, b in ((-1, 1), (0, 0), (1, 0), (2, 1))]
        elif kind == "shut":
            [g.put(x + a, y + b, "K") for a, b in ((-1, 0), (0, 1), (1, 1), (2, 0))]


def full(who, eyes="open", arm="down", dy=0, flip=False, kick=0):
    g = Grid(32)
    cx, cy, rx, ry = 15.5, 13, 12.3, 9.4
    if who == "ghost":
        g.ell(cx, 13, 11.3, 10.5, "R")
        for y in range(13, 28):
            for x in range(32):
                hem = 26.2 + 1.6 * math.sin((x + kick * 3) * 1.05)
                if abs(x - cx) <= 11.2 - (y - 13) * .12 and y <= hem: g.put(x, y, "R")
        g.shade(cx, 16, 12.2, 13.5)
    elif who == "octo":
        for i, x in enumerate((5, 10, 15.5, 21, 26)):
            lift = 1 if (i + kick) % 2 else 0
            g.ell(x, 23.5 - lift, 2.6, 4.6, "D" if i % 2 else "R")
            g.put(x, 26 - lift, "Y"); g.put(x, 24 - lift, "Y")
        g.ell(cx, 12.5, 12, 10.2, "R"); g.shade(cx, 12.5, 12, 10.2)
        for x, y in ((21, 5), (23, 7), (19, 4)): g.put(x, y, "D")
    else:
        # legs and body first, the head sits on top
        for s in (-1, 1): g.ell(cx + s * (3.6 + .5 * kick), 27.6, 2.5, 1.9, "D")
        if who == "bat":
            w = [(12, 20), (6, 18), (0, 15 if arm == "up" else 20), (1.5, 26), (4, 24), (6.5, 27), (9, 24.5), (12, 26)]
            for pts in (w, g.mirror(w)): g.poly(pts, "V")
            for x in (3, 4, 5, 6, 7): g.put(x, 19 + (x % 2), "D"); g.put(31 - x, 19 + (x % 2), "D")
        if who == "cat":
            for i, (x, y) in enumerate(((22, 27), (24, 26), (26, 25), (27, 23), (27, 21))): g.ell(x, y - (kick if i > 2 else 0), 1.4, 1.4, "R")
        g.ell(cx, 24, 6, 4.6, "R"); g.ell(cx, 24.8, 3.6, 3.2, "Y")
        if who == "cat":
            e = [(4, 11), (4.4, .8), (13.6, 6)]
            for pts in (e, g.mirror(e)): g.poly(pts, "R")
            e = [(6, 8), (6, 3.6), (10.5, 6.5)]
            for pts in (e, g.mirror(e)): g.poly(pts, "P")
        if who == "bat":
            e = [(3.4, 11), (2.2, .2), (7.5, 1.6), (13, 6)]
            for pts in (e, g.mirror(e)): g.poly(pts, "R")
            e = [(5, 9), (4.4, 2.8), (7, 3.6), (10.5, 7)]
            for pts in (e, g.mirror(e)): g.poly(pts, "V")
        if who == "frog":
            g.ell(cx, 14.5, rx, 8.2, "R")
            for x in (8, 23): g.ell(x, 6.8, 4.9, 4.9, "R")
            g.shade(cx, 13.5, rx + .4, 9.6)
            g.ell(cx, 19.5, 8, 2.6, "Y", "RD")
        else:
            g.ell(cx, cy, rx, ry, "R"); g.shade(cx, cy, rx, ry)
        if who == "cat":
            for x in (13, 15, 16, 18): g.put(x, 5, "V"); g.put(x, 6, "V")
            g.ell(cx, 17.6, 4.2, 2.6, "Y")
    # arms
    hand = {"out": (28.6, 21), "up": (28.6, 14.5)}.get(arm)
    if hand and who != "bat":
        for i in range(6):
            t = i / 5; g.ell(21.5 + (hand[0] - 21.5) * t, 22 + (hand[1] - 22) * t, 1.5, 1.5, "R")
    g.outline(); g.rim(range(5, 20) if who != "frog" else range(8, 20))
    if arm == "out":
        for x, y in ((31, 19), (31, 21), (30, 23)): g.put(x, y, "W")
    # face
    ex, ey = (10, 21), 13
    if who == "frog": ex, ey = (8, 23), 7
    if who == "ghost": ey = 12
    for i, x in enumerate(ex): eye(g, x, ey, eyes, True, i == 0)
    if who == "cat":
        g.put(15, 16, "P"); g.put(16, 16, "P")
        for x, y in ((15, 17), (16, 17), (14, 18), (17, 18), (13, 17), (18, 17)): g.put(x, y, "K")
        for x in (4, 5, 6): g.put(x, 17, "V"); g.put(31 - x, 17, "V")
    elif who == "bat":
        for x in range(13, 19): g.put(x, 17, "K")
        g.put(13, 18, "W"); g.put(18, 18, "W")
    elif who == "ghost":
        if eyes == "wide": g.ell(15.5, 18.5, 1.6, 2.1, "K")
        else: [g.put(x, y, "K") for x, y in ((14, 16), (15, 17), (16, 17), (17, 16))]
    elif who == "frog":
        for x in range(9, 23): g.put(x, 16, "K")
        g.put(8, 15, "K"); g.put(23, 15, "K")
    elif who == "octo":
        g.ell(15.5, 17.5, 1.7, 1.6, "K"); g.put(15, 17, "P"); g.put(16, 17, "P")
    if who != "cat" or True:
        for x in (6, 24):
            y = {"frog": 14, "ghost": 16}.get(who, 16 if who != "cat" else 15)
            g.put(x, y, "P"); g.put(x + 1, y, "P")
    return g.rows(dy, flip)


def mini(who, eyes="open", dy=0):
    g = Grid(16)
    if who == "cat":
        e = [(1, 7), (1.2, .6), (6.6, 3.6)]
        for pts in (e, g.mirror(e)): g.poly(pts, "R")
    if who == "bat":
        e = [(1, 7), (.6, .1), (3.6, .8), (6.4, 4)]
        for pts in (e, g.mirror(e)): g.poly(pts, "R")
    if who == "frog":
        g.ell(7.5, 9.8, 6.5, 4.6, "R")
        for x in (3.5, 11.5): g.ell(x, 4.8, 3, 3, "R")
        g.shade(7.5, 8.8, 6.9, 6.2); g.ell(7.5, 12.8, 4, 1.4, "Y", "RD")
    elif who == "ghost":
        g.ell(7.5, 7.5, 6, 6, "R")
        for x in range(2, 14):
            for y in range(8, 15 if x % 4 in (1, 2) else 14): g.put(x, y, "R")
        g.shade(7.5, 8.8, 6.6, 7.6)
    elif who == "octo":
        for i, x in enumerate((2, 5.5, 9.5, 13)): g.ell(x, 12.5, 1.5, 2, "D" if i % 2 else "R")
        g.ell(7.5, 7, 6.4, 5.8, "R"); g.shade(7.5, 7, 6.4, 5.8)
    else:
        g.ell(7.5, 8.8, 6.5, 5.3, "R"); g.shade(7.5, 8.8, 6.5, 5.3)
        if who == "cat":
            for x in (2, 12): g.put(x, 4, "P"); g.put(x + 1, 5, "P") if x == 2 else g.put(x, 5, "P")
            g.put(7, 4, "V"); g.put(8, 4, "V")
        else:
            for x in (2, 13): g.put(x, 3, "V"); g.put(x, 4, "V")
    g.outline(); g.rim((5, 6, 9, 10))
    ey = {"frog": 5, "ghost": 7, "octo": 7}.get(who, 8)
    for i, x in enumerate((3, 11) if who == "frog" else (4, 10)): eye(g, x, ey, eyes, False, i == 0)
    if who == "cat": g.put(7, 10, "P"); g.put(8, 10, "P"); [g.put(x, 11, "K") for x in (6, 7, 8, 9)]
    if who == "bat": [g.put(x, 11, "K") for x in (6, 7, 8, 9)]; g.put(6, 12, "W"); g.put(9, 12, "W")
    if who == "ghost": g.put(7, 10, "K"); g.put(8, 10, "K")
    if who == "frog": [g.put(x, 10, "K") for x in range(4, 12)]
    if who == "octo": g.put(7, 10, "K"); g.put(8, 10, "K")
    py = {"frog": 9}.get(who, 10)
    g.put(3, py, "P"); g.put(12, py, "P")
    return g.rows(dy)


def sheet(size, fps, frames):
    return {"w": size, "h": size, "fps": fps, "frames": frames}


def sprites(who):
    f = lambda *a, **k: full(who, *a, **k)
    m = lambda *a, **k: mini(who, *a, **k)
    upside = who == "bat"      # bats hang by their feet, like the spider; the others hold the thread
    return {
        "full_idle": sheet(32, 4, [f(), f(dy=-1), f("shut"), f()]),
        "full_hang": sheet(32, 3, [f(flip=upside), f(flip=upside, dy=1 if upside else -1, kick=1)]),
        "full_swing": sheet(32, 6, [f(), f(kick=1, dy=-1), f(arm="up"), f(kick=1)]),
        "full_shoot_web": sheet(32, 9, [f(), f(arm="out", dy=-1), f(arm="out")]),
        "full_happy": sheet(32, 5, [f("happy"), f("happy", dy=-1, kick=1), f("happy"), f("happy", dy=-1, kick=1)]),
        "full_sleepy": sheet(32, 2, [f("shut", dy=1), f("shut")]),
        "full_alarmed": sheet(32, 4, [f("wide"), f("wide", dy=-1, kick=1)]),
        "full_wave": sheet(32, 6, [f(arm="out"), f(arm="up"), f(arm="out")]),
        "mini_idle": sheet(16, 4, [m(), m(), m("shut"), m()]),
        "mini_blink": sheet(16, 4, [m("shut"), m()]),
        "mini_happy": sheet(16, 5, [m("happy"), m("happy", dy=-1), m("happy"), m("happy", dy=-1)]),
        "mini_sleepy": sheet(16, 2, [m("shut"), m("shut", dy=1)]),
        "mini_alarmed": sheet(16, 4, [m("wide"), m("wide", dy=-1)]),
    }


out = {"palette": INK, "avatars": [
    {"id": i, "name": n, "ramp": {"L": l, "R": r, "D": d, "V": v}, "sprites": sprites(i)} for i, n, l, r, d, v in AVATARS]}
json.dump(out, open("design/avatars.json", "w"), indent=1)
