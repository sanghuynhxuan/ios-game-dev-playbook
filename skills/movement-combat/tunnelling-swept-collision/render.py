"""Renders media/tunnelling.png: discrete frames jump over a thin wall, the swept test finds the hit.
Numbers match main.swift. The two panels use equal x/y scale."""
import os, sys, math
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "_common"))
from miniplot import Plot, COLORS
from PIL import Image

GREY, RED, BLUE = (140, 140, 140), COLORS[1], COLORS[0]

def panel1():
    pl = Plot(780, 250, (0, 28), (-3, 3), "A: bullet 600 u/s at 60 Hz = 10 units per frame, wall 1 unit thick", "x (units)", "",
              margins=(40, 20, 44, 44), yticks=[])
    pl.rect(14, -3, 15, 3, fill=(205, 205, 205), outline=(80, 80, 80), width=2)
    pl.text(14.5, -2.3, "wall", anchor="mm")
    for i, x in enumerate([3, 13, 23]):
        pl.rect(x - 0.1, -0.1, x + 0.1, 0.1, fill=GREY, outline=(60, 60, 60))
        pl.text(x, -0.4, "frame %d" % (i + 1), anchor="ma", color=(90, 90, 90))
        pl.text(x, 0.4, "no overlap", anchor=("rb" if x == 13 else "mb"), color=(90, 90, 90), dx=(4 if x == 13 else 0))
    pl.line([(13, 0), (23, 0)], BLUE, 2)
    pl.dashed((3, 0), (13, 0), BLUE, 2)
    pl.dot(13.9, 0, RED, 6)
    pl.text(13.9, 2.2, "swept hit, t = 0.09", color=RED, anchor="rm", dx=-8)
    pl.dashed((13.9, 2.0), (13.9, 0.2), RED, 1.2)
    return pl.image()

def circle(pl, c, r, outline, fill=None, width=2):
    X0, Y0, X1, Y1 = pl.X(c[0] - r), pl.Y(c[1] + r), pl.X(c[0] + r), pl.Y(c[1] - r)
    pl.d.ellipse([(X0, Y0), (X1, Y1)], outline=outline, fill=fill, width=int(width * pl.S))

def panel2():
    pl = Plot(780, 470, (-1, 15), (-1.5, 7.5), "B: circle r = 0.7 falling 8 units per frame onto a thin segment", "x (units)", "y (units)",
              margins=(70, 20, 44, 52), xticks=[0, 2, 4, 6, 8, 10, 12, 14], yticks=[-1, 1, 3, 5, 7])
    pl.line([(2, 0), (12, 0)], (60, 60, 60), 4)
    r = 0.7
    for x, (tstr, t) in [(6, ("flat side", 6.3 / 8)), (12.5, ("end cap", None))]:
        for y in (7, -1):
            circle(pl, (x, y), r, GREY)
        pl.line([(x, 7), (x, -1)], BLUE, 2)
        if t is not None:
            cy = 7 - 8 * t
            circle(pl, (x, cy), r, RED, (250, 215, 215))
            pl.dot(x, 0, RED, 4)
        else:
            dx = 0.5; dy = math.sqrt(r * r - dx * dx); cy = dy
            circle(pl, (x, cy), r, RED, (250, 215, 215))
            pl.dot(12, 0, RED, 4)
            pl.line([(x, cy), (x + 1.4 * dx / r, cy + 1.4 * dy / r)], RED, 2)
    pl.text(6, 3.4, "frames at y = 7, -1: the circle never overlaps", anchor="mm", color=(90, 90, 90))
    pl.text(7.1, 0.55, "hit at t = 0.79, normal up", anchor="lm", color=RED)
    pl.text(12.5 + 0.1, 3.4, "end cap: normal slants", anchor="mm", color=RED, dx=0)
    return pl.image()

a, b = panel1(), panel2()
out = Image.new("RGB", (780, 250 + 470), "white")
out.paste(a, (0, 0)); out.paste(b, (0, 250))
out.save(os.path.join(os.path.dirname(__file__), "media", "tunnelling.png"), optimize=True)
