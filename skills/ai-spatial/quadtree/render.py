#!/usr/bin/env python3
"""Compile the Swift sample, run --dump, draw media/quadtree.png (Pillow)."""
import os, subprocess, tempfile, shutil
from PIL import Image, ImageDraw

here = os.path.dirname(os.path.abspath(__file__))
tmp = tempfile.mkdtemp()
try:
    exe = os.path.join(tmp, "dump")
    subprocess.check_call(["swiftc", "-O", os.path.join(here, "Quadtree.swift"), os.path.join(here, "main.swift"), "-o", exe])
    out = subprocess.check_output([exe, "--dump"], text=True).splitlines()
finally:
    shutil.rmtree(tmp)

leaves, pts, qr = [], [], None
for line in out:
    t = line.split()
    if t[0] == "leaf": leaves.append(tuple(map(float, t[1:5])))
    elif t[0] == "p": pts.append((float(t[1]), float(t[2])))
    elif t[0] == "query": qr = tuple(map(float, t[1:5]))

S = 6
W = 100 * S
img = Image.new("RGB", (W, W), (20, 24, 32)); d = ImageDraw.Draw(img)
def hit(r): return not (r[0] > qr[2] or r[2] < qr[0] or r[1] > qr[3] or r[3] < qr[1])
visited = 0
for r in leaves:
    if hit(r):
        visited += 1
        d.rectangle([r[0]*S, r[1]*S, r[2]*S, r[3]*S], fill=(44, 58, 90))
for r in leaves:
    d.rectangle([r[0]*S, r[1]*S, r[2]*S, r[3]*S], outline=(70, 80, 100))
n = 0
for (x, y) in pts:
    inside = qr[0] <= x <= qr[2] and qr[1] <= y <= qr[3]
    n += inside
    c = (255, 200, 60) if inside else (150, 160, 180)
    d.ellipse([x*S-3, y*S-3, x*S+3, y*S+3], fill=c)
d.rectangle([qr[0]*S, qr[1]*S, qr[2]*S, qr[3]*S], outline=(255, 90, 90), width=2)
d.text((8, 8), f"{len(pts)} points, {len(leaves)} leaves, query visits {visited} leaves, {n} hits", fill=(235, 235, 235))
os.makedirs(os.path.join(here, "media"), exist_ok=True)
img.save(os.path.join(here, "media", "quadtree.png"), optimize=True)
print("wrote media/quadtree.png")
