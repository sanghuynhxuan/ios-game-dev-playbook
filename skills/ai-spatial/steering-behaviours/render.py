#!/usr/bin/env python3
"""Compile the Swift sample, run --dump, write media/flock.gif (numpy + Pillow)."""
import os, math, subprocess, tempfile, shutil
from PIL import Image, ImageDraw

here = os.path.dirname(os.path.abspath(__file__))
tmp = tempfile.mkdtemp()
try:
    exe = os.path.join(tmp, "dump")
    subprocess.check_call(["swiftc", "-O", os.path.join(here, "Steering.swift"), os.path.join(here, "main.swift"), "-o", exe])
    out = subprocess.check_output([exe, "--dump"], text=True).splitlines()
finally:
    shutil.rmtree(tmp)

obstacles, frames = [], []
for line in out:
    k, _, rest = line.partition(" ")
    if k == "obstacle": obstacles.append(tuple(map(float, rest.split())))
    elif k == "frame": frames.append([tuple(map(float, a.split(","))) for a in rest.split()])

S = 4; W = 100 * S
BG, OB, FG, TR = (18, 22, 30), (92, 100, 120), (255, 205, 70), (110, 90, 40)
sel = frames[::2][:96]
imgs = []
for n, fr in enumerate(sel):
    im = Image.new("RGB", (W, W), BG); d = ImageDraw.Draw(im)
    for (x, y, r) in obstacles:
        d.ellipse([(x - r) * S, (y - r) * S, (x + r) * S, (y + r) * S], fill=OB)
    for k in range(1, 6):                       # short fading trail from earlier frames
        if n - k < 0: break
        for (x, y, vx, vy) in sel[n - k]:
            d.point((x * S, y * S), fill=TR)
    for (x, y, vx, vy) in fr:
        a = math.atan2(vy, vx); px, py = x * S, y * S
        pts = [(px + 7 * math.cos(a), py + 7 * math.sin(a)),
               (px + 4 * math.cos(a + 2.5), py + 4 * math.sin(a + 2.5)),
               (px + 4 * math.cos(a - 2.5), py + 4 * math.sin(a - 2.5))]
        d.polygon(pts, fill=FG)
    d.text((6, 6), "separation + alignment + cohesion + wander + obstacle avoidance", fill=(220, 220, 220))
    imgs.append(im)
pal = imgs[0].quantize(colors=16, method=Image.Quantize.MEDIANCUT)
q = [i.quantize(palette=pal, dither=Image.Dither.NONE) for i in imgs]
os.makedirs(os.path.join(here, "media"), exist_ok=True)
q[0].save(os.path.join(here, "media", "flock.gif"), save_all=True, append_images=q[1:], duration=50, loop=0, optimize=True, disposal=1)
print("wrote media/flock.gif", len(q), "frames")
