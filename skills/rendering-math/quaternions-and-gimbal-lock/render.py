"""Render slerp vs nlerp: angle-vs-time plot and a strip of arrow poses. CPU, numpy + Pillow."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
from PIL import Image, ImageDraw
import viz

TOTAL = np.radians(178.0)           # rotation about Z from pose A to pose B
qa = np.array([1.0, 0, 0, 0])       # w, x, y, z
qb = np.array([np.cos(TOTAL / 2), 0, 0, np.sin(TOTAL / 2)])

def slerp(t):
    d = qa @ qb
    th = np.arccos(d)
    return (np.sin((1 - t) * th) * qa + np.sin(t * th) * qb) / np.sin(th)

def nlerp(t):
    q = (1 - t) * qa + t * qb
    return q / np.linalg.norm(q)

def lerp_raw(t):
    return (1 - t) * qa + t * qb

def angle(q):
    return 2 * np.arctan2(abs(q[3]), abs(q[0]))   # rotation about Z

ts = np.linspace(0, 1, 101)
deg = lambda f: np.degrees([angle(f(t)) for t in ts])
plot = viz.plot([
    dict(x=ts, y=ts * 178, color=viz.GRAY, label="ideal (constant speed)", width=1),
    dict(x=ts, y=deg(slerp), color=viz.BLUE, label="slerp", width=3),
    dict(x=ts, y=deg(nlerp), color=viz.ORANGE, label="nlerp (lerp + normalize)", width=3),
], (0, 1), (0, 190), "Angle from pose A, 178 degree turn", "t", "degrees", size=(480, 330))
# the plot legend overlaps nothing important: it sits in the upper left, curves start lower left

def arrow(img, q, color):
    d = ImageDraw.Draw(img)
    a = angle(q) * np.sign(q[3] if abs(q[3]) > 1e-9 else 1) * np.sign(q[0] if abs(q[0]) > 1e-9 else 1)
    cx, cy = img.width / 2, img.height / 2
    L = img.width * 0.38
    tip = (cx + L * np.cos(a), cy - L * np.sin(a))
    d.line([(cx, cy), tip], fill=color, width=4)
    for s in (-1, 1):
        ba = a + np.pi + s * 0.45
        d.line([tip, (tip[0] + 0.3 * L * np.cos(ba), tip[1] - 0.3 * L * np.sin(ba))], fill=color, width=4)

def strip(f, color, n=9):
    cells = []
    for i in range(n):
        im = Image.new("RGB", (86, 86), (255, 255, 255))
        d = ImageDraw.Draw(im)
        d.rectangle([0, 0, 85, 85], outline=viz.GRID)
        d.line([(43, 43), (43 + 33, 43)], fill=viz.GRAY, width=1)   # pose A direction
        arrow(im, f(i / (n - 1)), color)
        viz.text(d, (4, 3), "t=%.2f" % (i / (n - 1)), 11, viz.INK)
        cells.append(im)
    out = Image.new("RGB", (n * 88, 86), (255, 255, 255))
    for i, c in enumerate(cells):
        out.paste(c, (i * 88, 0))
    return out

s1, s2 = strip(slerp, viz.BLUE), strip(nlerp, viz.ORANGE)
W = s1.width
canvas = Image.new("RGB", (W + 20, 330 + 20 + 2 * 112 + 20), (245, 246, 249))
canvas.paste(plot, (10, 10))
d = ImageDraw.Draw(canvas)
viz.text(d, (510, 40), "Same 178 degree turn, nine equal steps in t.", 14)
viz.text(d, (510, 62), "slerp: arrows are evenly spaced.", 14, viz.BLUE)
viz.text(d, (510, 84), "nlerp: spacing is uneven, slower near the", 14, viz.ORANGE)
viz.text(d, (510, 104), "ends and faster in the middle (about 2x at 180).", 14, viz.ORANGE)
viz.text(d, (510, 140), "Unnormalized lerp is worse: the quaternion", 14)
viz.text(d, (510, 160), "shrinks to length %.2f at t=0.5, so it is" % np.linalg.norm(lerp_raw(0.5)), 14)
viz.text(d, (510, 180), "not a valid rotation until you normalize.", 14)
y = 350
viz.text(d, (10, y), "slerp", 15, viz.BLUE); canvas.paste(s1, (10, y + 20))
y += 112
viz.text(d, (10, y), "nlerp", 15, viz.ORANGE); canvas.paste(s2, (10, y + 20))
viz.save(canvas, os.path.join(viz.media_dir(__file__), "slerp-vs-nlerp.png"))
