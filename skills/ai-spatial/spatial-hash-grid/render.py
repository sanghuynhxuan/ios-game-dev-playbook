#!/usr/bin/env python3
"""Compile the Swift sample, run it with --dump, draw media/grid.png (numpy + Pillow)."""
import os, subprocess, tempfile, shutil
from PIL import Image, ImageDraw

here = os.path.dirname(os.path.abspath(__file__))
tmp = tempfile.mkdtemp()
try:
    exe = os.path.join(tmp, "dump")
    subprocess.check_call(["swiftc", "-O", os.path.join(here, "SpatialHashGrid.swift"),
                           os.path.join(here, "main.swift"), "-o", exe])
    out = subprocess.check_output([exe, "--dump"], text=True).splitlines()
finally:
    shutil.rmtree(tmp)

cell = world = 0; q = None; pts = []
for line in out:
    t = line.split()
    if t[0] == "cell": cell, world = float(t[1]), float(t[3])
    elif t[0] == "query": q = tuple(map(float, t[1:4]))
    elif t[0] == "p": pts.append((float(t[1]), float(t[2])))

S = 6  # pixels per world unit
W = int(world * S)
img = Image.new("RGB", (W, W), (20, 24, 32))
d = ImageDraw.Draw(img)
qx, qy, qr = q
# cells touched by the query box
x0, x1 = int((qx - qr) // cell), int((qx + qr) // cell)
y0, y1 = int((qy - qr) // cell), int((qy + qr) // cell)
for cy in range(y0, y1 + 1):
    for cx in range(x0, x1 + 1):
        d.rectangle([cx * cell * S, cy * cell * S, (cx + 1) * cell * S, (cy + 1) * cell * S], fill=(48, 62, 96))
for i in range(int(world / cell) + 1):
    d.line([(i * cell * S, 0), (i * cell * S, W)], fill=(52, 58, 72))
    d.line([(0, i * cell * S), (W, i * cell * S)], fill=(52, 58, 72))
hit = 0
for (x, y) in pts:
    inside = (x - qx) ** 2 + (y - qy) ** 2 <= qr * qr
    hit += inside
    c = (255, 200, 60) if inside else (130, 140, 160)
    r = 4 if inside else 3
    d.ellipse([x * S - r, y * S - r, x * S + r, y * S + r], fill=c)
d.ellipse([(qx - qr) * S, (qy - qr) * S, (qx + qr) * S, (qy + qr) * S], outline=(255, 90, 90), width=2)
d.text((8, 8), f"{len(pts)} points, {hit} in radius, {(x1-x0+1)*(y1-y0+1)} cells scanned of {int(world/cell)**2}", fill=(230, 230, 230))
os.makedirs(os.path.join(here, "media"), exist_ok=True)
img.save(os.path.join(here, "media", "grid.png"), optimize=True)
print("wrote media/grid.png")
