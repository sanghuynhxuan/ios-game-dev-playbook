#!/usr/bin/env python3
"""Compile the Swift sample, run --dump, draw media/astar.png: A* vs Dijkstra (Pillow)."""
import os, subprocess, tempfile, shutil
from PIL import Image, ImageDraw

here = os.path.dirname(os.path.abspath(__file__))
tmp = tempfile.mkdtemp()
try:
    exe = os.path.join(tmp, "dump")
    subprocess.check_call(["swiftc", "-O", os.path.join(here, "AStar.swift"), os.path.join(here, "main.swift"), "-o", exe])
    out = subprocess.check_output([exe, "--dump"], text=True).splitlines()
finally:
    shutil.rmtree(tmp)

runs, cur = [], None
for line in out:
    k, _, rest = line.partition(" ")
    if k == "grid": W, H = map(int, rest.split())
    elif k == "cost": cost = [int(c) for c in rest]
    elif k == "run":
        name, ex, c = rest.rsplit(" ", 2)
        cur = {"name": name, "expanded": int(ex), "cost": float(c)}; runs.append(cur)
    elif k in ("path", "closed", "open"): cur[k] = set(map(int, rest.split())) if k != "path" else list(map(int, rest.split()))

S = 12; top = 34; gap = 12
img = Image.new("RGB", (W * S * 2 + gap, H * S + top), (20, 24, 32)); d = ImageDraw.Draw(img)
for n, r in enumerate(runs):
    ox = n * (W * S + gap)
    d.text((ox + 6, 6), f"{r['name']}: expanded {r['expanded']} cells, path cost {r['cost']:.1f}", fill=(235, 235, 235))
    d.text((ox + 6, 19), "white wall, brown mud (cost 4), blue closed, green open, yellow path", fill=(150, 155, 170))
    for i, c in enumerate(cost):
        x, y = i % W, i // W
        col = (38, 44, 56)
        if c == 0: col = (230, 230, 235)
        elif c == 4: col = (92, 66, 40)
        elif i in r["closed"]: col = (52, 90, 150)
        elif i in r["open"]: col = (60, 150, 90)
        if c == 4 and i in r["closed"]: col = (110, 90, 120)
        d.rectangle([ox + x * S, top + y * S, ox + x * S + S - 2, top + y * S + S - 2], fill=col)
    pts = [(ox + (i % W) * S + S // 2 - 1, top + (i // W) * S + S // 2 - 1) for i in r["path"]]
    d.line(pts, fill=(255, 210, 60), width=3)
    for p, c in ((pts[0], (255, 90, 90)), (pts[-1], (255, 90, 255))):
        d.ellipse([p[0] - 5, p[1] - 5, p[0] + 5, p[1] + 5], fill=c)
os.makedirs(os.path.join(here, "media"), exist_ok=True)
img.save(os.path.join(here, "media", "astar.png"), optimize=True)
print("wrote media/astar.png")
