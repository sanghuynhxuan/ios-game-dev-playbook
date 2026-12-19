"""Tiny plotting and image helpers shared by the render scripts (numpy + Pillow only)."""
import sys
sys.dont_write_bytecode = True
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFont

INK = (30, 34, 44)
GRID = (225, 228, 235)
BG = (255, 255, 255)
BLUE = (42, 111, 219)
ORANGE = (232, 113, 10)
GREEN = (26, 152, 80)
RED = (200, 40, 50)
PURPLE = (130, 70, 180)
GRAY = (130, 135, 145)

_fonts = {}


def font(size=14):
    if size not in _fonts:
        _fonts[size] = ImageFont.load_default(size)
    return _fonts[size]


def text(d, xy, s, size=14, fill=INK, anchor="la"):
    d.text(xy, s, font=font(size), fill=fill, anchor=anchor)


def media_dir(script_file):
    p = os.path.join(os.path.dirname(os.path.abspath(script_file)), "media")
    os.makedirs(p, exist_ok=True)
    return p


def to_img(arr):
    a = np.clip(np.asarray(arr), 0.0, 1.0)
    return Image.fromarray((a * 255 + 0.5).astype(np.uint8))


def save(img, path):
    img.save(path, optimize=True)
    if os.path.getsize(path) > 380 * 1024:
        img.convert("P", palette=Image.ADAPTIVE, colors=128).save(path, optimize=True)
    assert os.path.getsize(path) < 400 * 1024, path
    print("wrote", os.path.basename(path), os.path.getsize(path) // 1024, "KB")


def titled(img, title, size=16, pad=26):
    out = Image.new("RGB", (img.width, img.height + pad), BG)
    out.paste(img, (0, pad))
    text(ImageDraw.Draw(out), (img.width // 2, pad // 2), title, size, INK, "mm")
    return out


def tile(images, cols, titles=None, gap=8, size=16):
    if titles:
        images = [titled(im, t, size) for im, t in zip(images, titles)]
    w = max(i.width for i in images)
    h = max(i.height for i in images)
    rows = (len(images) + cols - 1) // cols
    out = Image.new("RGB", (cols * w + (cols + 1) * gap, rows * h + (rows + 1) * gap), (245, 246, 249))
    for k, im in enumerate(images):
        r, c = divmod(k, cols)
        out.paste(im, (gap + c * (w + gap), gap + r * (h + gap)))
    return out


def _ticks(lo, hi, log):
    if log:
        a, b = int(np.floor(lo)), int(np.ceil(hi))
        return [(v, "1e%d" % v) for v in range(a, b + 1) if lo - 1e-9 <= v <= hi + 1e-9]
    n = 5
    step = (hi - lo) / n
    mag = 10 ** np.floor(np.log10(step))
    for m in (1, 2, 2.5, 5, 10):
        if step <= m * mag:
            step = m * mag
            break
    start = np.ceil(lo / step) * step
    out = []
    v = start
    while v <= hi + 1e-9:
        out.append((v, ("%g" % (0.0 if abs(v) < 1e-9 else round(v, 6)))))
        v += step
    return out


def plot(series, xlim, ylim, title="", xlabel="", ylabel="", size=(640, 380),
         logx=False, logy=False, hlines=(), legend=True):
    """series: list of dict(x=, y=, color=, label=, width=, dots=bool). Log axes take real values."""
    W, H = size
    img = Image.new("RGB", size, BG)
    d = ImageDraw.Draw(img)
    L, R, T, B = 70, 16, 34, 52
    fx = (lambda v: np.log10(v)) if logx else (lambda v: v)
    fy = (lambda v: np.log10(v)) if logy else (lambda v: v)
    x0, x1 = fx(xlim[0]), fx(xlim[1])
    y0, y1 = fy(ylim[0]), fy(ylim[1])

    def px(x):
        return L + (fx(np.asarray(x, dtype=float)) - x0) / (x1 - x0) * (W - L - R)

    def py(y):
        return H - B - (fy(np.asarray(y, dtype=float)) - y0) / (y1 - y0) * (H - T - B)

    for v, lab in _ticks(x0, x1, logx):
        X = L + (v - x0) / (x1 - x0) * (W - L - R)
        d.line([(X, T), (X, H - B)], fill=GRID)
        text(d, (X, H - B + 6), lab, 12, INK, "ma")
    for v, lab in _ticks(y0, y1, logy):
        Y = H - B - (v - y0) / (y1 - y0) * (H - T - B)
        d.line([(L, Y), (W - R, Y)], fill=GRID)
        text(d, (L - 6, Y), lab, 12, INK, "rm")
    d.rectangle([L, T, W - R, H - B], outline=GRAY)
    for hv, col in hlines:
        Y = float(py(hv))
        d.line([(L, Y), (W - R, Y)], fill=col, width=1)
    for s in series:
        xs, ys = px(s["x"]), py(s["y"])
        pts = [(float(a), float(b)) for a, b in zip(xs, ys) if T - 40 <= b <= H - B + 40]
        if s.get("dots"):
            for p in pts:
                d.ellipse([p[0] - 2, p[1] - 2, p[0] + 2, p[1] + 2], fill=s["color"])
        elif len(pts) > 1:
            d.line(pts, fill=s["color"], width=s.get("width", 2), joint="curve")
    text(d, (W // 2, 8), title, 15, INK, "ma")
    text(d, (L + (W - L - R) // 2, H - 8), xlabel, 13, INK, "ms")
    # y label as small rotated text
    lab = Image.new("RGBA", (200, 20), (255, 255, 255, 0))
    text(ImageDraw.Draw(lab), (100, 10), ylabel, 13, INK, "mm")
    lab = lab.rotate(90, expand=True)
    img.paste(lab, (2, T + (H - T - B) // 2 - 100), lab)
    if legend:
        ly = T + 6
        for s in series:
            if not s.get("label"):
                continue
            d.line([(L + 10, ly + 7), (L + 30, ly + 7)], fill=s["color"], width=3)
            text(d, (L + 36, ly), s["label"], 12, INK)
            ly += 17
    return img


def heat(t):
    """t in [0,1] -> rgb float array (dark blue, cyan, green, yellow, red)."""
    stops = np.array([[0.05, 0.05, 0.25], [0.0, 0.5, 0.9], [0.1, 0.75, 0.35], [0.98, 0.85, 0.1], [0.85, 0.1, 0.1]])
    t = np.clip(np.asarray(t, dtype=float), 0, 1) * (len(stops) - 1)
    i = np.minimum(t.astype(int), len(stops) - 2)
    f = (t - i)[..., None]
    return stops[i] * (1 - f) + stops[i + 1] * f
