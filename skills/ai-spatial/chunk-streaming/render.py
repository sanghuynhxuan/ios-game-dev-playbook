#!/usr/bin/env python3
"""Compile, run --dump, draw media/chunks.png (Pillow)."""
import os, subprocess, tempfile, shutil
from PIL import Image, ImageDraw
here = os.path.dirname(os.path.abspath(__file__)); tmp = tempfile.mkdtemp()
try:
    exe = os.path.join(tmp, "d")
    subprocess.check_call(["swiftc", "-O", os.path.join(here, "ChunkStreamer.swift"), os.path.join(here, "main.swift"), "-o", exe])
    out = subprocess.check_output([exe, "--dump"], text=True).splitlines()
finally:
    shutil.rmtree(tmp)
cells, trail = {}, []
for l in out:
    t = l.split()
    if t[0] == "chunk": size, radius, hyst = float(t[1]), float(t[3]), float(t[5])
    elif t[0] == "player": px, py = float(t[1]), float(t[2])
    elif t[0] == "trail": trail = [tuple(map(float, p.split(","))) for p in t[1:]]
    elif t[0] == "c": cells[(int(t[1]), int(t[2]))] = t[3]
    elif t[0] == "events": ev = t[1:]
xs = [c[0] for c in cells] + [0]; ys = [c[1] for c in cells] + [0]
R = radius + hyst + 0.5
x0 = min(trail[0][0] / size - 1, px / size - R); x1 = px / size + R
y0 = min(-1, py / size - R); y1 = py / size + R
S = 30; W = max(int((x1 - x0) * S), 620); H = int((y1 - y0) * S) + 44
img = Image.new("RGB", (W, H), (18, 22, 30)); d = ImageDraw.Draw(img)
col = {"loaded": (60, 120, 90), "loading": (230, 170, 50), "queued": (70, 90, 140)}
def sx(x): return (x / size - x0) * S
def sy(y): return (y / size - y0) * S + 44
for (cx, cy), st in cells.items():
    d.rectangle([sx(cx * size) + 1, sy(cy * size) + 1, sx((cx + 1) * size) - 1, sy((cy + 1) * size) - 1], fill=col[st])
d.line([(sx(x), sy(y)) for x, y in trail], fill=(255, 255, 255), width=2)
for r, c in ((radius, (255, 210, 60)), (radius + hyst, (255, 110, 110))):
    d.ellipse([sx(px) - r * S, sy(py) - r * S, sx(px) + r * S, sy(py) + r * S], outline=c, width=2)
d.ellipse([sx(px) - 5, sy(py) - 5, sx(px) + 5, sy(py) + 5], fill=(255, 255, 255))
d.text((8, 6), "green loaded, orange loading, blue queued. Yellow ring = load radius, red ring = unload radius", fill=(235, 235, 235))
d.text((8, 22), f"Walk of 95 frames: {ev[0]} loads, {ev[1]} unloads, {ev[2]} cancelled", fill=(235, 235, 235))
os.makedirs(os.path.join(here, "media"), exist_ok=True)
img.save(os.path.join(here, "media", "chunks.png"), optimize=True); print("ok")
