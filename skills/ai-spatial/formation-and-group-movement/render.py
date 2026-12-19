#!/usr/bin/env python3
"""Compile, run --dump, draw media/formation.png: snapshots of a wedge marching around two corners (Pillow)."""
import os, subprocess, tempfile, shutil, math
from PIL import Image, ImageDraw
here = os.path.dirname(os.path.abspath(__file__)); tmp = tempfile.mkdtemp()
try:
    exe = os.path.join(tmp, "d")
    subprocess.check_call(["swiftc", "-O", os.path.join(here, "Formation.swift"), os.path.join(here, "main.swift"), "-o", exe])
    out = subprocess.check_output([exe, "--dump"], text=True).splitlines()
finally:
    shutil.rmtree(tmp)
snaps = []
for l in out:
    t = l.split()
    if t[0] == "snap": snaps.append({"t": int(t[1]), "leader": (float(t[3]), float(t[4])), "h": float(t[6]), "lag": float(t[8]), "s": []})
    elif t[0] == "s": snaps[-1]["s"].append((float(t[1]), float(t[2])))
allx = [p[0] for s in snaps for p in s["s"]]; ally = [p[1] for s in snaps for p in s["s"]]
x0, x1, y0, y1 = min(allx) - 4, max(allx) + 4, min(ally) - 4, max(ally) + 4
S = 14; W = int((x1 - x0) * S); H = int((y1 - y0) * S) + 30
img = Image.new("RGB", (W, H), (18, 22, 30)); d = ImageDraw.Draw(img)
def P(p): return ((p[0] - x0) * S, (p[1] - y0) * S + 30)
d.line([P(s["leader"]) for s in snaps], fill=(70, 80, 100), width=2)
n = len(snaps)
for i, s in enumerate(snaps):
    f = 0.25 + 0.75 * i / max(1, n - 1)
    col = (int(255 * f), int(200 * f), int(60 * f))
    for p in s["s"]:
        x, y = P(p); d.ellipse([x - 3, y - 3, x + 3, y + 3], fill=col)
    lx, ly = P(s["leader"]); a = s["h"]
    d.line([(lx, ly), (lx + 14 * math.cos(a), ly + 14 * math.sin(a))], fill=(255, 255, 255), width=1)
    d.ellipse([lx - 3, ly - 3, lx + 3, ly + 3], outline=(255, 255, 255))
first, last = snaps[0], snaps[-1]
d.text((8, 8), f"15 soldiers, wedge, optimal slot assignment. Snapshots every 1.5 s (older = darker), white = leader and heading. Start lag {first['lag']:.1f}, end lag {last['lag']:.2f}.", fill=(235, 235, 235))
os.makedirs(os.path.join(here, "media"), exist_ok=True)
img.save(os.path.join(here, "media", "formation.png"), optimize=True); print("ok", W, H)
