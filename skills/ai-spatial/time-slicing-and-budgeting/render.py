#!/usr/bin/env python3
"""Compile, run --dump, draw media/frametimes.png: spike vs sliced frame cost (Pillow)."""
import os, subprocess, tempfile, shutil
from PIL import Image, ImageDraw
here = os.path.dirname(os.path.abspath(__file__)); tmp = tempfile.mkdtemp()
try:
    exe = os.path.join(tmp, "d")
    subprocess.check_call(["swiftc", "-O", os.path.join(here, "TimeSlicing.swift"), os.path.join(here, "main.swift"), "-o", exe])
    out = subprocess.check_output([exe, "--dump"], text=True).splitlines()
finally:
    shutil.rmtree(tmp)
data = {l.split()[0]: list(map(float, l.split()[1:])) for l in out}
W, H = 900, 520
img = Image.new("RGB", (W, H), (20, 24, 32)); d = ImageDraw.Draw(img)
mx = 26.0
for pi, (key, title, col) in enumerate([("naive", "All 500 agents think on the same frame every 30 frames", (255, 110, 110)), ("sliced", "Same work, 2 ms AI budget per frame", (110, 220, 140))]):
    top = 40 + pi * 240; h = 180
    d.text((20, top - 22), title, fill=(235, 235, 235))
    d.rectangle([20, top, 880, top + h], outline=(80, 90, 110))
    y16 = top + h * (1 - 16.7 / mx)
    d.line([(20, y16), (880, y16)], fill=(255, 200, 60)); d.text((24, y16 - 12), "16.7 ms (60 fps)", fill=(255, 200, 60))
    v = data[key]
    for i, x in enumerate(v):
        x0 = 20 + 860 * i / len(v); bh = h * x / mx
        d.rectangle([x0, top + h - bh, x0 + 860 / len(v) - 1, top + h], fill=col)
    d.text((700, top + 6), f"max {max(v):.1f} ms, mean {sum(v)/len(v):.1f} ms", fill=(235, 235, 235))
os.makedirs(os.path.join(here, "media"), exist_ok=True)
img.save(os.path.join(here, "media", "frametimes.png"), optimize=True); print("ok")
