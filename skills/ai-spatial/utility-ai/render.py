#!/usr/bin/env python3
"""Compile, run --dump, draw media/utility.png: response curves and flip-flop timelines (Pillow)."""
import os, subprocess, tempfile, shutil
from PIL import Image, ImageDraw
here = os.path.dirname(os.path.abspath(__file__)); tmp = tempfile.mkdtemp()
try:
    exe = os.path.join(tmp, "d")
    subprocess.check_call(["swiftc", "-O", os.path.join(here, "UtilityAI.swift"), os.path.join(here, "main.swift"), "-o", exe])
    out = subprocess.check_output([exe, "--dump"], text=True).splitlines()
finally:
    shutil.rmtree(tmp)
curves, runs = [], []
for l in out:
    k, _, r = l.partition(" ")
    if k == "curve": n, v = r.split("|"); curves.append((n, list(map(float, v.split()))))
    if k == "run": n, sw, xs, cs = r.split("|"); runs.append((n, int(sw), list(map(float, xs.split())), list(map(int, cs.split()))))
W, H = 900, 560
img = Image.new("RGB", (W, H), (20, 24, 32)); d = ImageDraw.Draw(img)
cols = [(255, 200, 60), (90, 200, 255), (255, 120, 120), (140, 230, 140), (200, 150, 255)]
d.text((20, 12), "Response curves (input 0..1 on x, score 0..1 on y)", fill=(235, 235, 235))
x0, y0, w, h = 40, 40, 360, 220
d.rectangle([x0, y0, x0 + w, y0 + h], outline=(80, 90, 110))
for i, (n, v) in enumerate(curves):
    pts = [(x0 + w * j / 50, y0 + h * (1 - y)) for j, y in enumerate(v)]
    d.line(pts, fill=cols[i], width=2); d.text((x0 + w + 12, y0 + 10 + 16 * i), n, fill=cols[i])
for ri, (n, sw, xs, cs) in enumerate(runs):
    top = 300 + ri * 125
    d.text((20, top - 18), f"{n}: {sw} switches in 30 s (input hovers at the crossover 0.5, noisy)", fill=(235, 235, 235))
    d.rectangle([20, top, 880, top + 100], outline=(80, 90, 110))
    d.line([(20, top + 50), (880, top + 50)], fill=(60, 66, 80))
    d.line([(20 + 860 * i / 299, top + 100 - 100 * (x - 0.4) / 0.2) for i, x in enumerate(xs)], fill=(120, 130, 150), width=1)
    for i, c in enumerate(cs):
        d.rectangle([20 + 860 * i / 300, top + 104, 20 + 860 * (i + 1) / 300, top + 112], fill=cols[0] if c == 0 else cols[1])
os.makedirs(os.path.join(here, "media"), exist_ok=True)
img.save(os.path.join(here, "media", "utility.png"), optimize=True); print("ok")
