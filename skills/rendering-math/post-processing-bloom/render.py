"""CPU bloom: HDR scene, clipped without bloom, with bloom. Dual-resolution blur chain. numpy + Pillow."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
import viz

W, H = 330, 250
ys, xs = np.mgrid[0:H, 0:W].astype(float)
img = np.zeros((H, W, 3)) + np.array([0.02, 0.03, 0.06]) + 0.04 * (ys / H)[..., None]
def disc(cx, cy, r, col, soft=1.5):
    a = np.clip((r - np.hypot(xs - cx, ys - cy)) / soft, 0, 1)[..., None]
    return a * np.array(col)
img += 0.25 * disc(70, 190, 60, (0.4, 0.3, 0.2), 3) + 0.4 * disc(250, 180, 45, (0.2, 0.3, 0.5), 3)     # dim objects
img += disc(80, 70, 14, (14, 9, 3))          # a lamp, 14x over white
img += disc(180, 60, 8, (3, 10, 14))         # cyan neon
img += disc(260, 90, 10, (12, 4, 12))        # magenta light
img += disc(150, 150, 5, (30, 30, 24))       # very hot core
img *= 1.0

def gauss1(r, s):
    k = np.exp(-np.arange(-r, r + 1) ** 2 / (2 * s * s)); return k / k.sum()
def blur(a, r, s):
    k = gauss1(r, s)
    p = np.pad(a, ((0, 0), (r, r), (0, 0)), mode="edge")
    t = sum(k[i] * p[:, i:i + a.shape[1]] for i in range(2 * r + 1))
    p = np.pad(t, ((r, r), (0, 0), (0, 0)), mode="edge")
    return sum(k[i] * p[i:i + a.shape[0]] for i in range(2 * r + 1))
def down(a): return a[:a.shape[0] // 2 * 2, :a.shape[1] // 2 * 2].reshape(a.shape[0] // 2, 2, a.shape[1] // 2, 2, 3).mean((1, 3))
def up(a, shape): return np.repeat(np.repeat(a, 2, 0), 2, 1)[:shape[0], :shape[1]] if a.shape[0] * 2 >= shape[0] else a

def bright(a, thr=1.0, knee=0.3):
    lum = a.max(-1, keepdims=True)
    soft = np.clip(lum - thr + knee, 0, 2 * knee); soft = soft ** 2 / (4 * knee + 1e-5)
    return a * (np.maximum(soft, lum - thr) / np.maximum(lum, 1e-5))

b = bright(img)
glow = np.zeros_like(img); cur = b; shape = img.shape
levels = []
for lvl in range(4):
    levels.append(blur(cur, 5, 2.2)); cur = down(cur)
for lvl, g in enumerate(levels):
    big = g
    for _ in range(lvl):
        big = blur(np.repeat(np.repeat(big, 2, 0), 2, 1), 3, 2.0)   # nearest upsample + small blur = smooth
    glow += big[:H, :W] if big.shape[0] >= H else np.pad(big, ((0, H - big.shape[0]), (0, W - big.shape[1]), (0, 0)), mode="edge")
glow /= 4
out = img + 1.6 * glow

def tm(a): return np.clip(a, 0, 1) ** (1 / 2.2)
def tm_aces(a):
    a = a * 0.8
    return np.clip((a * (2.51 * a + 0.03)) / (a * (2.43 * a + 0.59) + 0.14), 0, 1) ** (1 / 2.2)
panels = [viz.to_img(tm(img)), viz.to_img(tm(b)), viz.to_img(tm(1.6 * glow * 2)), viz.to_img(tm(out)), viz.to_img(tm_aces(out))]
titles = ["1 HDR scene, clipped", "2 bright pass (threshold 1)", "3 blurred chain (4 levels, x2 for display)", "4 scene + glow, clipped", "5 scene + glow, tone mapped"]
viz.save(viz.tile(panels[:2] + [panels[2]] + [panels[3], panels[4]], 3, titles, size=12), os.path.join(viz.media_dir(__file__), "bloom.png"))
