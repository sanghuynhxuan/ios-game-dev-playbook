import numpy as np
from PIL import Image, ImageDraw

def nice(v):
    return f"{v:.3g}"

def plot(g, box, series, title, xl, yl, logy=False, colors=None, xr=None, yr=None):
    """Tiny line plot. box=(x0,y0,x1,y1). series=[(label, xs, ys)]. Draws axes, ticks, legend."""
    x0, y0, x1, y1 = box
    colors = colors or [(200, 70, 50), (50, 110, 200), (40, 150, 80), (150, 90, 190), (210, 150, 30)]
    allx = np.concatenate([np.asarray(s[1], float) for s in series]); ally = np.concatenate([np.asarray(s[2], float) for s in series])
    xmin, xmax = xr or (allx.min(), allx.max()); ymin, ymax = yr or (ally.min(), ally.max())
    tf = (lambda v: np.log10(np.maximum(v, 1e-9))) if logy else (lambda v: v)
    ty0, ty1 = tf(ymin), tf(ymax)
    if ty1 == ty0: ty1 = ty0 + 1
    if xmax == xmin: xmax = xmin + 1
    px = lambda x: x0 + (x - xmin) / (xmax - xmin) * (x1 - x0)
    py = lambda y: y1 - (tf(y) - ty0) / (ty1 - ty0) * (y1 - y0)
    g.rectangle(box, outline=(0, 0, 0))
    g.text((x0, y0 - 18), title, fill=(0, 0, 0))
    for i in range(5):
        fx = xmin + (xmax - xmin) * i / 4
        g.line([px(fx), y1, px(fx), y1 + 4], fill=(0, 0, 0)); g.text((px(fx) - 8, y1 + 6), nice(fx), fill=(60, 60, 60))
        fy = ymin + (ymax - ymin) * i / 4 if not logy else 10 ** (ty0 + (ty1 - ty0) * i / 4)
        g.line([x0 - 4, py(fy), x0, py(fy)], fill=(0, 0, 0)); g.text((x0 - 44, py(fy) - 5), nice(fy), fill=(60, 60, 60))
        g.line([x0, py(fy), x1, py(fy)], fill=(225, 225, 225))
    g.text((x0 + (x1 - x0) // 2 - 40, y1 + 22), xl, fill=(0, 0, 0)); g.text((x0 - 44, y0 - 6 if False else y1 + 38), "y: " + yl, fill=(90, 90, 90))
    for k, (lab, xs, ys) in enumerate(series):
        c = colors[k % len(colors)]
        g.line([(px(a), py(b)) for a, b in zip(xs, ys)], fill=c, width=2)
        g.line([x0 + 8, y0 + 10 + 13 * k, x0 + 26, y0 + 10 + 13 * k], fill=c, width=3); g.text((x0 + 30, y0 + 5 + 13 * k), lab, fill=(0, 0, 0))

# usage: python3 render.py <dump_dir> <out_png>
import sys
d, out = sys.argv[1], sys.argv[2]
a = np.genfromtxt(f"{d}/curves.csv", delimiter=",", names=True)
img = Image.new("RGB", (1080, 330), "white"); g = ImageDraw.Draw(img)
L = a["level"]
plot(g, (60, 40, 340, 250), [("linear", L, a["linear"]), ("poly p=1.23", L, a["poly"]), ("exp 1.12", L, a["exp"])], "XP cost of each level (log y)", "level", "XP (log scale)", logy=True)
plot(g, (410, 40, 690, 250), [("linear", L, a["lin_min"]), ("poly", L, a["poly_min"]), ("exp", L, a["exp_min"])], "Minutes spent on each level", "level", "minutes")
plot(g, (760, 40, 1040, 250), [("poly total", L, a["cum_poly_h"])], "Cumulative hours (poly)", "level", "hours")
img.save(out, optimize=True)
