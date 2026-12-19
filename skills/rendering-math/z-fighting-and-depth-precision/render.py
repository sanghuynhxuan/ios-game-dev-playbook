"""Depth resolution vs distance, and a z-fighting render of a decal 2 cm above a ground plane."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
from PIL import Image
import viz

f32 = np.float32
def dstd(z, n, f): return (f32(f) * (z - f32(n)) / (z * f32(f - n))).astype(f32)
def drev(z, n, f): return (f32(n) * (f32(f) - z) / (z * f32(f - n))).astype(f32)
def deriv(z, n, f): return (f * n / (z * z * (f - n)))
def q24(d): return np.round(d.astype(np.float64) * (2**24 - 1)) / (2**24 - 1)

z = np.logspace(0, 3, 300).astype(f32)
n, f = 0.1, 1000.0
curves = [
    dict(x=z, y=(1 / (2**24 - 1)) / deriv(z.astype(float), n, f), color=viz.ORANGE, label="standard, 24 bit, near 0.1", width=3),
    dict(x=z, y=(1 / (2**24 - 1)) / deriv(z.astype(float), 1.0, f), color=viz.PURPLE, label="standard, 24 bit, near 1.0", width=2),
    dict(x=z, y=np.spacing(dstd(z, n, f)).astype(float) / deriv(z.astype(float), n, f), color=viz.RED, label="standard, float32, near 0.1 (same as 24 bit)", width=2),
    dict(x=z, y=np.spacing(drev(z, n, f)).astype(float) / deriv(z.astype(float), n, f), color=viz.BLUE, label="reverse-Z, float32, near 0.1", width=3),
]
plot = viz.plot(curves, (1, 1000), (1e-6, 10), "Smallest depth difference the buffer can store", "distance z", "resolution (world units)",
                size=(640, 380), logx=True, logy=True)
from PIL import ImageDraw

# z-fight render: ground y=0, decal at y=0.001, camera height 300 looking at the horizon, slightly rolled
Wd, Hd, focal, roll = 330, 280, 260.0, np.radians(7)
ys, xs = np.mgrid[0:Hd, 0:Wd].astype(float)
cx, cy = Wd / 2, 40.0
xr, yr = xs - cx, ys - cy
yrot = yr * np.cos(roll) + xr * np.sin(roll)
below = yrot > 8.0
tan_a = np.where(below, yrot / focal, np.nan)
cam_h = 30.0
zg = (cam_h / tan_a).astype(f32)
zd = ((cam_h - 0.001) / tan_a).astype(f32)

def panel(win_decal, title):
    img = np.where(win_decal[..., None], np.array([0.93, 0.55, 0.15]), np.array([0.35, 0.45, 0.62]))
    img = np.where(below[..., None], img, 0.93)
    wrong = np.sum(below & ~win_decal) / np.sum(below)
    return viz.titled(viz.to_img(img), "%s (%.0f%% wrong)" % (title, wrong * 100), 12)

ok = np.isfinite(zg)
zg_s = np.where(ok, zg, f32(1)); zd_s = np.where(ok, zd, f32(1))
w1 = q24(dstd(zd_s, 0.1, 1000)) < q24(dstd(zg_s, 0.1, 1000))
w2 = q24(dstd(zd_s, 1.0, 1000)) < q24(dstd(zg_s, 1.0, 1000))
w3 = drev(zd_s, 0.1, 1000) > drev(zg_s, 0.1, 1000)
p1 = panel(w1, "standard 24 bit, near 0.1")
p2 = panel(w2, "standard 24 bit, near 1.0")
p3 = panel(w3, "reverse-Z float32, near 0.1")
row = viz.tile([p1, p2, p3], 3)
out = Image.new("RGB", (max(plot.width, row.width), plot.height + row.height + 24), (245, 246, 249))
out.paste(plot, ((out.width - plot.width) // 2, 0)); out.paste(row, (0, plot.height))
d = ImageDraw.Draw(out)
viz.text(d, (out.width // 2, plot.height + row.height + 6), "Orange = the decal wins (correct). Blue = the ground wins: the decal flickers away. Camera 30 units high, decal 1 mm above the ground.", 12, viz.INK, "ma")
viz.save(out, os.path.join(viz.media_dir(__file__), "depth-resolution.png"))
