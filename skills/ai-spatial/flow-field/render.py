#!/usr/bin/env python3
"""Compile the Swift sample, run --dump, draw media/flowfield.png (numpy + Pillow)."""
import os, subprocess, tempfile, shutil
import numpy as np
from PIL import Image, ImageDraw

here = os.path.dirname(os.path.abspath(__file__))
tmp = tempfile.mkdtemp()
try:
    exe = os.path.join(tmp, "dump")
    subprocess.check_call(["swiftc", "-O", os.path.join(here, "FlowField.swift"), os.path.join(here, "main.swift"), "-o", exe])
    out = subprocess.check_output([exe, "--dump"], text=True).splitlines()
finally:
    shutil.rmtree(tmp)

trails = []
for line in out:
    k, _, rest = line.partition(" ")
    if k == "grid": W, H = map(int, rest.split())
    elif k == "cost": cost = np.array([int(c) for c in rest]).reshape(H, W)
    elif k == "integ": integ = np.array([np.inf if v == "inf" else float(v) for v in rest.split()]).reshape(H, W)
    elif k == "dir": dirs = np.array([[float(a) for a in v.split(",")] for v in rest.split()]).reshape(H, W, 2)
    elif k == "trail": trails.append([tuple(map(float, p.split(","))) for p in rest.split()])

S = 16
img = Image.new("RGB", (W * S, H * S + 24), (20, 24, 32)); d = ImageDraw.Draw(img)
finite = integ[np.isfinite(integ)]
mx = finite.max()
for y in range(H):
    for x in range(W):
        px, py = x * S, y * S + 24
        if cost[y, x] == 0:
            col = (225, 225, 232)
        elif not np.isfinite(integ[y, x]):
            col = (60, 30, 30)
        else:
            t = integ[y, x] / mx
            col = (int(30 + 40 * (1 - t)), int(50 + 90 * (1 - t)), int(90 + 120 * (1 - t)))
            if cost[y, x] == 4: col = (int(col[0] * 1.5), int(col[1] * 1.1), int(col[2] * 0.6))
        d.rectangle([px, py, px + S - 1, py + S - 1], fill=col)
        v = dirs[y, x]
        if cost[y, x] and (v[0] or v[1]):
            cx, cy = px + S / 2, py + S / 2
            ex, ey = cx + v[0] * S * 0.38, cy + v[1] * S * 0.38
            sx, sy = cx - v[0] * S * 0.3, cy - v[1] * S * 0.3
            d.line([(sx, sy), (ex, ey)], fill=(235, 235, 245), width=1)
            a = np.arctan2(v[1], v[0])
            for da in (2.6, -2.6):
                d.line([(ex, ey), (ex + 4 * np.cos(a + da), ey + 4 * np.sin(a + da))], fill=(235, 235, 245), width=1)
gy, gx = np.argwhere(integ == 0)[0]
d.ellipse([gx * S + 2, gy * S + 26, gx * S + S - 2, gy * S + S + 22], outline=(255, 90, 255), width=3)
for t in trails:
    pts = [(x * S, y * S + 24) for x, y in t]
    d.line(pts, fill=(255, 200, 60), width=2)
    d.ellipse([pts[0][0] - 3, pts[0][1] - 3, pts[0][0] + 3, pts[0][1] + 3], fill=(255, 90, 90))
d.text((8, 6), "flow field: 1 Dijkstra from the goal (magenta ring), arrows = per-cell direction, yellow = 16 units following it. Dark red = unreachable.", fill=(235, 235, 235))
os.makedirs(os.path.join(here, "media"), exist_ok=True)
img.save(os.path.join(here, "media", "flowfield.png"), optimize=True)
print("wrote media/flowfield.png")
