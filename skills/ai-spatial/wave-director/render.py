#!/usr/bin/env python3
"""Compile, run --dump, draw media/waves.png: budget curve and composition per wave (Pillow)."""
import os, subprocess, tempfile, shutil
from PIL import Image, ImageDraw
here = os.path.dirname(os.path.abspath(__file__)); tmp = tempfile.mkdtemp()
try:
    exe = os.path.join(tmp, "d")
    subprocess.check_call(["swiftc", "-O", os.path.join(here, "WaveDirector.swift"), os.path.join(here, "main.swift"), "-o", exe])
    out = subprocess.check_output([exe, "--dump"], text=True).splitlines()
finally:
    shutil.rmtree(tmp)
waves = []; types = []
for l in out:
    t = l.split()
    if t[0] == "wave": waves.append((int(t[1]), float(t[2]), list(map(int, t[3].split(",")))))
    elif t[0] == "types": types = [x.split(":") for x in t[1:]]
names = [n.replace("_", " ") for n, _ in types]; costs = [int(c) for _, c in types]
cols = [(150, 200, 150), (255, 200, 60), (90, 200, 255), (255, 140, 90), (200, 150, 255), (255, 90, 90), (255, 90, 200)]
W, H = 900, 520; left, top, pw, ph = 60, 40, 820, 400
img = Image.new("RGB", (W, H), (20, 24, 32)); d = ImageDraw.Draw(img)
mx = max(b for _, b, _ in waves) * 1.05
d.rectangle([left, top, left + pw, top + ph], outline=(80, 90, 110))
bw = pw / len(waves)
for i, (w, b, cnt) in enumerate(waves):
    y = top + ph
    for k, c in enumerate(cnt):
        h = ph * c * costs[k] / mx
        d.rectangle([left + i * bw + 3, y - h, left + (i + 1) * bw - 3, y], fill=cols[k]); y -= h
    d.text((left + i * bw + 2, top + ph + 6), str(w), fill=(200, 200, 200))
pts = [(left + (i + 0.5) * bw, top + ph - ph * b / mx) for i, (_, b, _) in enumerate(waves)]
d.line(pts, fill=(255, 255, 255), width=2)
for i, (w, b, _) in enumerate(waves):
    if w % 5 == 0: d.text((pts[i][0] - 10, pts[i][1] - 16), "boss", fill=(255, 150, 150))
    if w > 1 and (w - 1) % 5 == 0: d.text((pts[i][0] - 14, pts[i][1] - 16), "rest", fill=(150, 255, 170))
d.text((left, 12), "Budget points per wave (white line) and what it was spent on (stacked, height = points). Waves 1 to 30.", fill=(235, 235, 235))
for k, n in enumerate(names):
    d.rectangle([left + k * 118, 480, left + k * 118 + 10, 490], fill=cols[k]); d.text((left + k * 118 + 14, 478), f"{n} ({costs[k]})", fill=(220, 220, 220))
os.makedirs(os.path.join(here, "media"), exist_ok=True)
img.save(os.path.join(here, "media", "waves.png"), optimize=True); print("ok")
