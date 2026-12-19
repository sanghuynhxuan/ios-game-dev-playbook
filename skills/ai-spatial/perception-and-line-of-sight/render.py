#!/usr/bin/env python3
"""Compile, run --dump, draw media/visibility.png (Pillow)."""
import os, math, subprocess, tempfile, shutil
from PIL import Image, ImageDraw
here = os.path.dirname(os.path.abspath(__file__)); tmp = tempfile.mkdtemp()
try:
    exe = os.path.join(tmp, "d")
    subprocess.check_call(["swiftc", "-O", os.path.join(here, "Perception.swift"), os.path.join(here, "main.swift"), "-o", exe])
    out = subprocess.check_output([exe, "--dump"], text=True).splitlines()
finally:
    shutil.rmtree(tmp)
path = []
for l in out:
    k, _, r = l.partition(" ")
    if k == "grid": W, H = map(int, r.split())
    elif k == "wall": wall = r
    elif k == "vis": vis = r
    elif k == "obs": ox, oy, fa, fov, rng = map(float, r.split())
    elif k == "t": t = r.split(); path.append((float(t[0]), float(t[1]), t[2], (float(t[3]), float(t[4])) if t[3] != "none" else None))
S = 20
img = Image.new("RGB", (W * S, H * S + 24), (18, 22, 30)); d = ImageDraw.Draw(img)
for i in range(W * H):
    x, y = i % W, i // W; box = [x * S, y * S + 24, x * S + S - 1, y * S + S + 23]
    if wall[i] == "1": d.rectangle(box, fill=(150, 156, 172) if vis[i] == "1" else (80, 86, 100))
    elif vis[i] == "1": d.rectangle(box, fill=(70, 66, 30))
    else: d.rectangle(box, fill=(26, 30, 40))
for a in (fa - fov / 2, fa + fov / 2):
    d.line([(ox * S, oy * S + 24), ((ox + rng * math.cos(a)) * S, (oy + rng * math.sin(a)) * S + 24)], fill=(255, 210, 60), width=1)
d.ellipse([ox * S - 6, oy * S + 18, ox * S + 6, oy * S + 30], fill=(255, 90, 90))
cols = {"seeing": (90, 230, 120), "searching": (255, 170, 60), "unaware": (110, 160, 255)}
for (x, y, st, ls) in path:
    d.ellipse([x * S - 3, y * S + 21, x * S + 3, y * S + 27], fill=cols[st])
last = [p for p in path if p[2] == "searching"]
if last and last[0][3]:
    lx, ly = last[0][3]; d.rectangle([lx * S - 6, ly * S + 18, lx * S + 6, ly * S + 30], outline=(255, 170, 60), width=2)
d.text((8, 6), "red = guard, yellow lines = 90 degree cone, lit cells = visible. Target dots: green seen, orange remembered, blue unaware. Box = last seen spot.", fill=(235, 235, 235))
os.makedirs(os.path.join(here, "media"), exist_ok=True)
img.save(os.path.join(here, "media", "visibility.png"), optimize=True); print("ok")
