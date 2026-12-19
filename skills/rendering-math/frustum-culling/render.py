"""Top-down culling diagram: 2D frustum, circles colored by outside / intersecting / inside."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
from PIL import Image, ImageDraw
import viz

W, H = 760, 690
S = 15.5                     # pixels per world unit
CX, CY = W / 2, H - 50       # camera position in pixels
def px(x, z): return (CX + x * S, CY - z * S)   # z is forward distance (positive)

half = np.radians(32); near, far = 4.0, 30.0
# 2D planes n.p + d >= 0, p = (x, forward)
c, s = np.cos(half), np.sin(half)
planes = [(np.array([c, s]), 0.0),     # left:  points with x > -tan*forward
          (np.array([-c, s]), 0.0),    # right
          (np.array([0, 1.0]), -near), # near
          (np.array([0, -1.0]), far)]  # far

def classify(p, r):
    state = 2
    for n, d in planes:
        dist = n @ p + d
        if dist < -r: return 0
        if dist < r: state = 1
    return state

rng = np.random.default_rng(7)
objs = [(rng.uniform(-17, 17), rng.uniform(-5, 33), rng.uniform(0.5, 1.4)) for _ in range(150)]
img = Image.new("RGB", (W, H), (255, 255, 255)); d = ImageDraw.Draw(img)
for k in range(-20, 21, 5):
    d.line([px(k, -6), px(k, 34)], fill=viz.GRID)
for k in range(-5, 36, 5):
    d.line([px(-20, k), px(20, k)], fill=viz.GRID)
t = np.tan(half)
poly = [px(-near * t, near), px(-far * t, far), px(far * t, far), px(near * t, near)]
d.polygon(poly, fill=(236, 244, 255), outline=viz.BLUE)
d.line([px(0, 0), px(-far * t, far)], fill=viz.BLUE); d.line([px(0, 0), px(far * t, far)], fill=viz.BLUE)
counts = [0, 0, 0]
cols = [(185, 190, 200), viz.ORANGE, viz.GREEN]
for x, z, r in objs:
    k = classify(np.array([x, z]), r); counts[k] += 1
    p = px(x, z)
    d.ellipse([p[0] - r * S, p[1] - r * S, p[0] + r * S, p[1] + r * S], fill=cols[k] if k != 0 else None, outline=cols[k], width=2)
d.polygon([px(0, 0), px(-0.8, -1.4), px(0.8, -1.4)], fill=viz.INK)
viz.text(d, (CX + 14, CY + 6), "camera", 13)
viz.text(d, (px(0, near)[0] + 4, px(0, near)[1] - 4), "near", 12, viz.BLUE, "lb")
viz.text(d, (px(0, far)[0] + 4, px(0, far)[1] + 4), "far", 12, viz.BLUE, "la")
viz.text(d, (W / 2, 10), "Top-down view: sphere vs frustum planes (4 of 6 planes, side view omitted)", 15, viz.INK, "ma")
ly = 40
for lab, col, n, fill in [("outside: skip draw", (185, 190, 200), counts[0], False), ("intersecting: draw (could be clipped)", viz.ORANGE, counts[1], True),
                          ("fully inside: draw, children need no tests", viz.GREEN, counts[2], True)]:
    d.ellipse([14, ly, 30, ly + 16], fill=col if fill else None, outline=col, width=2)
    viz.text(d, (38, ly), "%s: %d" % (lab, n), 13); ly += 22
viz.save(img, os.path.join(viz.media_dir(__file__), "culling-topdown.png"))
