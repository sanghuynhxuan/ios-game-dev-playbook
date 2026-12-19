"""Pack the same sprites with shelf (unsorted and sorted) and maxrects, then show the seam bleed fix."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
from PIL import Image, ImageDraw
import viz

SIDE, PAD = 226, 1
rng = np.random.default_rng(5)
sizes = [(int(rng.integers(10, 50)), int(rng.integers(10, 50))) for _ in range(30)]
sizes += [(int(rng.integers(6, 12)), int(rng.integers(40, 100))) for _ in range(8)]    # tall strips (bars, ropes)
sizes += [(int(rng.integers(40, 100)), int(rng.integers(6, 12))) for _ in range(8)]    # wide strips (banners)
rng.shuffle(sizes)

def shelf(items):
    shelves, ny, out = [], 0, []   # shelf = [y, h, x]
    for i, (w, h) in items:
        pw, ph = w + 2 * PAD, h + 2 * PAD
        best = None
        for s in shelves:
            if s[1] >= ph and s[2] + pw <= SIDE and (best is None or s[1] < best[1]): best = s
        if best is None:
            if ny + ph > SIDE: out.append((i, None)); continue
            best = [ny, ph, 0]; shelves.append(best); ny += ph
        out.append((i, (best[2] + PAD, best[0] + PAD, w, h))); best[2] += pw
    return out

def maxrects(items):
    free, out = [(0, 0, SIDE, SIDE)], []
    for i, (w, h) in items:
        pw, ph = w + 2 * PAD, h + 2 * PAD
        best, bs, bl = None, 10**9, 10**9
        for f in free:
            if pw <= f[2] and ph <= f[3]:
                dx, dy = f[2] - pw, f[3] - ph
                sh, lg = min(dx, dy), max(dx, dy)
                if sh < bs or (sh == bs and lg < bl): best, bs, bl = f, sh, lg
        if best is None: out.append((i, None)); continue
        px, py = best[0], best[1]
        nf = []
        for f in free:
            if not (px < f[0] + f[2] and px + pw > f[0] and py < f[1] + f[3] and py + ph > f[1]): nf.append(f); continue
            if py > f[1]: nf.append((f[0], f[1], f[2], py - f[1]))
            if py + ph < f[1] + f[3]: nf.append((f[0], py + ph, f[2], f[1] + f[3] - py - ph))
            if px > f[0]: nf.append((f[0], f[1], px - f[0], f[3]))
            if px + pw < f[0] + f[2]: nf.append((px + pw, f[1], f[0] + f[2] - px - pw, f[3]))
        free = [a for k, a in enumerate(nf) if not any(j != k and b[0] <= a[0] and b[1] <= a[1] and b[0] + b[2] >= a[0] + a[2] and b[1] + b[3] >= a[1] + a[3] and (a != b or j < k) for j, b in enumerate(nf))]
        out.append((i, (px + PAD, py + PAD, w, h)))
    return out

def draw_atlas(res, title):
    im = Image.new("RGB", (SIDE, SIDE), (250, 250, 252)); d = ImageDraw.Draw(im)
    area = 0; miss = 0
    for i, r in res:
        if r is None: miss += 1; continue
        x, y, w, h = r; area += w * h
        col = tuple(int(c) for c in viz.heat((i * 0.37) % 1.0)[()] * 200 + 40)
        d.rectangle([x, y, x + w - 1, y + h - 1], fill=col, outline=(30, 30, 40))
    c = Image.new("RGB", (330, SIDE), (255, 255, 255)); c.paste(im, (52, 0))
    return viz.titled(c, "%s: %d%% used, %d left out" % (title, round(100 * area / SIDE**2), miss), 13)

items = list(enumerate(sizes))
by_h = sorted(items, key=lambda t: -t[1][1])
by_max = sorted(items, key=lambda t: -t[1][0] * t[1][1])
a1 = draw_atlas(shelf(items), "Shelf, input order")
a2 = draw_atlas(shelf(by_h), "Shelf, sorted by height")
a3 = draw_atlas(maxrects(by_max), "MaxRects, sorted by area")

# seam demo
def make(pad):
    A = np.zeros((16, 40, 3)); 
    red = np.zeros((8, 8, 3)); red[:] = (230, 30, 30)
    for k in range(8): red[k, k] = (255, 230, 120)
    green = np.zeros((8, 8, 3)); green[:] = (30, 200, 60)
    def blit(sp, x, y):
        for yy in range(-pad, 8 + pad):
            for xx in range(-pad, 8 + pad):
                A[y + yy, x + xx] = sp[min(max(yy, 0), 7), min(max(xx, 0), 7)]
    if pad == 0:
        blit(green, 8, 4); blit(red, 16, 4)
    else:
        blit(green, 8, 4); blit(red, 8 + 8 + 2 * pad + 0, 4)
    return A, (16 if pad == 0 else 8 + 8 + 2 * pad)

def bilinear(A, u, v):
    x, y = u - 0.5, v - 0.5
    x0, y0 = int(np.floor(x)), int(np.floor(y)); fx, fy = x - x0, y - y0
    g = lambda i, j: A[min(max(j, 0), A.shape[0] - 1), min(max(i, 0), A.shape[1] - 1)]
    return (g(x0, y0) * (1 - fx) * (1 - fy) + g(x0 + 1, y0) * fx * (1 - fy) + g(x0, y0 + 1) * (1 - fx) * fy + g(x0 + 1, y0 + 1) * fx * fy)

def seam(pad, title):
    A, x0 = make(pad); Z = 14
    im = np.full((8 * Z + 40, 330, 3), 245.0)
    for py in range(8 * Z):
        for px in range(8 * Z):
            im[20 + py, 109 + px] = bilinear(A, x0 + (px + 0.5) / Z, 4 + (py + 0.5) / Z)
    return viz.titled(Image.fromarray(im.astype(np.uint8)), title, 13)

s1 = seam(0, "No padding: neighbors leak")
s2 = seam(2, "Padding 2 + edge bleed: clean")
leg = Image.new("RGB", (330, 150), (255, 255, 255)); d = ImageDraw.Draw(leg)
for k, (t, c) in enumerate([("Same sprite, same UVs, bilinear filter.", viz.INK), ("Left: the edge samples straddle two sprites,", viz.RED),
                            ("(the leak shows as dark edges).", viz.RED), ("Right: edge pixels were copied outward", viz.GREEN),
                            ("into the padding, the filter reads red.", viz.GREEN), ("With mipmaps you need 2^level texels", viz.INK),
                            ("of padding (guess: 4 covers 2 mip levels).", viz.INK)]):
    viz.text(d, (10, 16 + k * 22), t, 13, c)
def fit(im, W=330, H=312):
    c = Image.new("RGB", (W, H), (255, 255, 255)); c.paste(im, ((W - im.width) // 2, 0)); return c
row1 = viz.tile([fit(x, 330, 276) for x in (a1, a2, a3)], 3)
row2 = viz.tile([fit(x, 330, 180) for x in (s1, s2, leg)], 3)
out = Image.new("RGB", (row1.width, row1.height + row2.height), (245, 246, 249)); out.paste(row1, (0, 0)); out.paste(row2, (0, row1.height))
viz.save(out, os.path.join(viz.media_dir(__file__), "atlas-and-seams.png"))
