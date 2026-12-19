"""Transparency: wrong vs right order vs order independent, and the premultiplied alpha halo."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
from PIL import Image, ImageDraw
import viz

S = 280
ys, xs = np.mgrid[0:S, 0:S].astype(float)
# three translucent discs: (cx, cy, radius, color, alpha, depth). Smaller depth = nearer the camera.
discs = [((95, 110), 80, (0.90, 0.15, 0.15), 0.55, 4.0),
         ((165, 110), 80, (0.15, 0.70, 0.25), 0.55, 8.0),
         ((130, 175), 80, (0.15, 0.30, 0.90), 0.55, 2.0)]
bg = np.array([0.97, 0.97, 0.94])
masks = [((xs - c[0]) ** 2 + (ys - c[1]) ** 2) < r * r for c, r, *_ in discs]

def composite(order):
    img = np.tile(bg, (S, S, 1))
    for i in order:
        col, a = np.array(discs[i][2]), discs[i][3]
        m = masks[i][..., None]
        img = np.where(m, img * (1 - a) + col * a, img)
    return img

def wboit():
    acc = np.zeros((S, S, 3)); acca = np.zeros((S, S)); rev = np.ones((S, S))
    for i, (c, r, col, a, z) in enumerate(discs):
        w = a * max(0.01, 3000 / (1 + (z / 10) ** 4))
        m = masks[i]
        acc[m] += np.array(col) * a * w; acca[m] += a * w; rev[m] *= (1 - a)
    avg = acc / np.maximum(acca, 1e-6)[..., None]
    out = avg * (1 - rev)[..., None] + bg * rev[..., None]
    return np.where((acca > 0)[..., None], out, bg)

submit = [2, 0, 1]                                   # near, middle, far: the worst order
wrong = composite(submit)
right = composite(sorted(range(3), key=lambda i: -discs[i][4]))
oit = wboit()
top = viz.tile([viz.to_img(wrong), viz.to_img(right), viz.to_img(oit)], 3,
               ["drawn near to far (wrong)", "sorted back to front (right)", "weighted blended OIT (approx.)"], size=13)

# premultiplied alpha halo
N, K = 16, 12
yy, xx = np.mgrid[0:N, 0:N].astype(float)
dist = np.hypot(xx - 7.5, yy - 7.5)
alpha = np.clip((5.5 - dist) / 1.0, 0, 1)
def sprite(hidden):
    rgb = np.where(alpha[..., None] > 0, np.array([0.9, 0.15, 0.1]), np.array(hidden))
    return rgb, alpha

def up(a):
    """bilinear upscale by K, separable, edge clamped"""
    def axis(arr, ax):
        n = arr.shape[ax]; m = n * K
        src = np.clip((np.arange(m) + 0.5) / K - 0.5, 0, n - 1)
        i0 = np.floor(src).astype(int); i1 = np.minimum(i0 + 1, n - 1); f = src - i0
        sh = [1] * arr.ndim; sh[ax] = m
        return np.take(arr, i0, ax) * (1 - f.reshape(sh)) + np.take(arr, i1, ax) * f.reshape(sh)
    return axis(axis(a, 0), 1)

def halo(hidden, bgcol, premult):
    rgb, a = sprite(hidden)
    if premult:
        p = up(rgb * a[..., None]); ua = up(a)
        out = p + np.array(bgcol) * (1 - ua)[..., None]
    else:
        urgb = up(rgb); ua = up(a)
        out = urgb * ua[..., None] + np.array(bgcol) * (1 - ua)[..., None]
    return viz.to_img(out)

dark, light = (0.10, 0.12, 0.25), (0.97, 0.97, 0.94)
bottom = viz.tile([halo((1, 1, 1), dark, False), halo((1, 1, 1), dark, True), halo((0, 0, 0), light, False), halo((0, 0, 0), light, True)], 4,
                  ["straight, hidden RGB white", "premultiplied", "straight, hidden RGB black", "premultiplied"], size=12)
out = Image.new("RGB", (max(top.width, bottom.width), top.height + bottom.height + 30), (245, 246, 249))
out.paste(top, ((out.width - top.width) // 2, 0)); out.paste(bottom, ((out.width - bottom.width) // 2, top.height + 30))
d = ImageDraw.Draw(out)
viz.text(d, (out.width // 2, top.height + 8), "Bilinear magnified 16x16 sprite over a dark and a light background: fringes appear only with straight alpha.", 13, viz.INK, "ma")
viz.save(out, os.path.join(viz.media_dir(__file__), "transparency.png"))
