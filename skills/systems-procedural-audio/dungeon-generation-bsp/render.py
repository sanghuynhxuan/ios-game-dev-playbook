"""usage: python3 render.py <dump_dir> <out_png>   (dump from: ./bsp dump <dir>)"""
import sys
from PIL import Image, ImageDraw
d, out = sys.argv[1], sys.argv[2]
S = 8
cols = {"0": (30, 32, 44), "1": (222, 205, 160), "2": (150, 160, 190)}
tiles = []
for name, seed in (("a", 7), ("b", 21), ("c", 99)):
    L = open(f"{d}/map_{name}.txt").read().split("\n")
    w, h, sx, sy = map(int, L[0].split()); ex, ey = map(int, L[1].split())
    im = Image.new("RGB", (w * S, h * S)); g = ImageDraw.Draw(im)
    for y in range(h):
        for x in range(w):
            g.rectangle([x * S, y * S, x * S + S - 1, y * S + S - 1], fill=cols[L[2 + y][x]])
    for (x, y, c) in ((sx, sy, (40, 170, 70)), (ex, ey, (210, 60, 50))):
        g.ellipse([x * S - 6, y * S - 6, x * S + 14, y * S + 14], fill=c, outline="white", width=2)
    tiles.append((f"seed {seed}", im))
W = sum(t[1].width for t in tiles) + 20 * (len(tiles) + 1)
img = Image.new("RGB", (W, tiles[0][1].height + 90), "white"); g = ImageDraw.Draw(img)
x = 20
for lab, im in tiles:
    img.paste(im, (x, 30)); g.text((x, 10), lab + " (green = start, red = farthest room)", fill="black"); x += im.width + 20
g.text((20, tiles[0][1].height + 44), "Dark = wall, tan = room floor, blue-grey = corridor. Each cell is one tile. 64 x 40 tiles.", fill="black")
img.save(out, optimize=True)
