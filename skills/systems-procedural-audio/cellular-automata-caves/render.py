"""usage: python3 render.py <dump_dir> <out_png>   (dump from: ./cave dump <dir>)"""
import sys
from PIL import Image, ImageDraw
d, out = sys.argv[1], sys.argv[2]
L = open(f"{d}/stages.txt").read().split("\n")
w, h = map(int, L[0].split()); S = 5
panels, i = [], 1
while i < len(L) and L[i]:
    title = L[i]; rows = L[i + 1:i + 1 + h]; i += 1 + h
    panels.append((title, rows))
passes = {"stage 0": "random noise (47% rock)", "stage 1": "after 1 pass", "stage 3": "after 3 passes", "stage 5": "after 5 passes", "final": "largest region kept"}
img = Image.new("RGB", (len(panels) * (w * S + 12) + 12, h * S + 50), "white"); g = ImageDraw.Draw(img)
for k, (t, rows) in enumerate(panels):
    x0 = 12 + k * (w * S + 12)
    g.text((x0, 8), passes.get(t, t), fill="black")
    for y in range(h):
        for x in range(w):
            c = (40, 36, 50) if rows[y][x] == "1" else (196, 176, 140)
            g.rectangle([x0 + x * S, 28 + y * S, x0 + x * S + S - 1, 28 + y * S + S - 1], fill=c)
img.save(out, optimize=True)
