#!/usr/bin/env python3
"""Cut a sprite/prop sheet into separate PNGs by finding EMPTY GAPS, not by dividing evenly.
Painted sheets rarely fill the whole image: an even NxM split slices things in half.

  python3 cut_sheet.py sheet.png outdir [--demo]
--demo builds a synthetic sheet first so you can see it work with no input art."""
import sys, pathlib
from PIL import Image, ImageDraw

def runs(profile, min_gap):
    """Return [(start,end)) of non-empty spans separated by >= min_gap empty entries."""
    spans, start, gap = [], None, 0
    for i, v in enumerate(profile):
        if v:
            if start is None: start = i
            gap = 0
        elif start is not None:
            gap += 1
            if gap >= min_gap: spans.append((start, i - gap + 1)); start, gap = None, 0
    if start is not None: spans.append((start, len(profile) - gap))
    return spans

def cut(img, out, min_gap=6):
    a = img.convert("RGBA").split()[3]
    w, h = img.size; px = a.load()
    rows = [any(px[x, y] > 8 for x in range(w)) for y in range(h)]
    n = 0
    for (y0, y1) in runs(rows, min_gap):
        cols = [any(px[x, y] > 8 for y in range(y0, y1)) for x in range(w)]
        for (x0, x1) in runs(cols, min_gap):
            img.crop((x0, y0, x1, y1)).save(out / f"cell_{n:02d}.png"); n += 1
    return n

def demo_sheet():
    im = Image.new("RGBA", (500, 360), (0, 0, 0, 0)); d = ImageDraw.Draw(im)
    for r in range(2):
        for c in range(3):
            x, y = 30 + c * 150 + c * (r * 5), 30 + r * 160
            d.ellipse((x, y, x + 80 + c * 15, y + 90 + r * 20), fill=(200, 80 + 40 * c, 60 + 50 * r, 255))
    return im

if __name__ == "__main__":
    out = pathlib.Path(sys.argv[2]); out.mkdir(parents=True, exist_ok=True)
    im = demo_sheet() if "--demo" in sys.argv else Image.open(sys.argv[1])
    print("cells:", cut(im, out))
