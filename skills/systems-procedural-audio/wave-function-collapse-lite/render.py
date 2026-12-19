"""usage: python3 render.py <dump_dir> <out_png>   (dump from: ./wfc dump <dir>)"""
import sys
from PIL import Image, ImageDraw
d, out = sys.argv[1], sys.argv[2]
L = open(f"{d}/wfc.txt").read().split("\n"); S = 12
pal = [(40, 90, 170), (230, 210, 140), (110, 180, 80), (40, 110, 50), (120, 120, 125)]
names = ["water", "sand", "grass", "forest", "rock"]
maps, i = [], 0
while i < len(L) and L[i]:
    maps.append((L[i], L[i + 1:i + 21])); i += 21
W, H = len(maps[0][1][0]) * S, 20 * S
img = Image.new("RGB", (len(maps) * (W + 16) + 16, H + 70), "white"); g = ImageDraw.Draw(img)
titles = ["seed 5", "seed 21", "seed 3, water rows pinned top and bottom"]
for k, (n, rows) in enumerate(maps):
    x0 = 16 + k * (W + 16); g.text((x0, 8), titles[k], fill="black")
    for y, r in enumerate(rows):
        for x, ch in enumerate(r): g.rectangle([x0 + x * S, 24 + y * S, x0 + x * S + S - 1, 24 + y * S + S - 1], fill=pal[int(ch)])
for k, (n, c) in enumerate(zip(names, pal)):
    x = 16 + k * 110; g.rectangle([x, H + 40, x + 14, H + 54], fill=c); g.text((x + 20, H + 42), n, fill="black")
g.text((16, H + 58), "Rule: neighbours must be the same tile or one step apart (water-sand-grass-forest-rock).", fill="black")
img.save(out, optimize=True)
