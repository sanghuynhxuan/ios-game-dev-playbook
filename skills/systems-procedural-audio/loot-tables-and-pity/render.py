"""Render loot charts. usage: python3 render.py <dump_dir> <out_png>   (dump_dir from: ./loot dump <dir>)"""
import sys, numpy as np
from PIL import Image, ImageDraw
d, out = sys.argv[1], sys.argv[2]
def col(name): return np.loadtxt(f"{d}/{name}", delimiter=",", ndmin=1)
nop, pit = col("gaps_nopity.csv"), col("gaps_pity.csv")
curve = np.loadtxt(f"{d}/curve.csv", delimiter=",")
W, H = 1000, 340
img = Image.new("RGB", (W, H), "white"); g = ImageDraw.Draw(img)
def panel(x0, title, xl, yl):
    g.rectangle([x0, 40, x0 + 300, 280], outline="black")
    g.text((x0, 12), title, fill="black"); g.text((x0 + 90, 300), xl, fill="black"); g.text((x0, 318), yl, fill="gray")
def hist(x0, data, color, maxx, bins):
    h, _ = np.histogram(data, bins=bins, range=(0, maxx)); h = h / h.max() if h.max() else h
    bw = 300 / bins
    for i, v in enumerate(h):
        g.rectangle([x0 + i * bw + 1, 280 - v * 230, x0 + (i + 1) * bw - 1, 280], fill=color)
panel(20, "No pity: pulls between legendaries", "pulls between drops (0 to 800)", "y: relative count")
hist(20, nop, (200, 80, 60), 800, 40)
panel(350, "With pity: same, capped", "pulls between drops (0 to 100)", "y: relative count")
hist(350, pit, (60, 120, 200), 100, 50)
g.line([350 + 300 * 90 / 100, 40, 350 + 300 * 90 / 100, 280], fill="black"); g.text((350 + 150, 46), "hard cap 90", fill="black")
panel(680, "Legendary rate by pull number", "pulls since last legendary (1 to 90)", "y: drop chance (0 to 100%)")
pts = [(680 + 300 * (k - 1) / 89, 280 - 240 * r) for k, r in curve]
g.line(pts, fill=(60, 120, 200), width=3)
g.text((690, 262), "base 0.6% until soft pity at 74", fill="black")
img.save(out, optimize=True)
