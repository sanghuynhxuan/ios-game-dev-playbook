"""Overdraw heat map for a CPU scene: sprites, UI panels, particles. numpy + Pillow."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
from PIL import Image, ImageDraw
import viz

W, H = 300, 420
rng = np.random.default_rng(3)
quads = []   # (x, y, w, h, depth, blended, color)
quads.append((0, 0, W, H, 100, False, (0.55, 0.75, 0.95)))                 # sky
quads.append((0, 250, W, 170, 90, False, (0.45, 0.65, 0.35)))              # ground
for _ in range(14):                                                        # large opaque background layers (parallax, mountains)
    w, h = int(rng.integers(120, 300)), int(rng.integers(60, 160)); x, y = int(rng.integers(0, W - 100)), int(rng.integers(120, 300))
    quads.append((x, y, min(w, W - x), min(h, H - y), 80 - len(quads), False, tuple(rng.uniform(0.4, 0.8, 3))))
for _ in range(25):                                                        # opaque sprites
    w = int(rng.integers(30, 70)); x, y = int(rng.integers(0, W - w)), int(rng.integers(150, H - w))
    quads.append((x, y, w, w, 50 - len(quads) * 0.1, False, tuple(rng.uniform(0.2, 0.9, 3))))
for _ in range(70):                                                        # smoke particles, translucent, clustered
    w = int(rng.integers(50, 100)); cx, cy = 150 + rng.normal(0, 25), 260 + rng.normal(0, 30)
    quads.append((int(cx - w / 2), int(cy - w / 2), w, w, 20 + rng.uniform(0, 5), True, (0.8, 0.8, 0.8)))
for k in range(3):                                                         # UI panels, translucent
    quads.append((10, 10 + k * 40, 280, 34, 1, True, (0.1, 0.1, 0.1)))

def heat_counts(mode):
    cnt = np.zeros((H, W), int); z = np.full((H, W), np.inf)
    opaque = [q for q in quads if not q[5]]; blended = [q for q in quads if q[5]]
    if mode == "sorted": opaque = sorted(opaque, key=lambda q: q[4])
    if mode == "backtofront": opaque = sorted(opaque, key=lambda q: -q[4])
    for x, y, w, h, d, b, c in opaque:
        sl = (slice(y, min(H, y + h)), slice(x, min(W, x + w)))
        passed = d < z[sl]
        cnt[sl] += passed; z[sl] = np.where(passed, d, z[sl])
    for x, y, w, h, d, b, c in blended:
        sl = (slice(y, min(H, y + h)), slice(x, min(W, x + w)))
        cnt[sl] += d < z[sl]
    return cnt

def colorize(cnt, vmax=12):
    img = viz.heat(np.clip(cnt / vmax, 0, 1)); img[cnt == 0] = 0.0
    return viz.to_img(img)

# final color: painter order back to front
fin = np.ones((H, W, 3)) * 0.9
for x, y, w, h, d, b, c in sorted(quads, key=lambda q: -q[4]):
    sl = (slice(y, min(H, y + h)), slice(x, min(W, x + w)))
    a = 0.22 if b else 1.0
    fin[sl] = fin[sl] * (1 - a) + np.array(c) * a
bad = heat_counts("backtofront"); good = heat_counts("sorted")
cov = (bad > 0).sum()
p1 = viz.titled(viz.to_img(fin), "the scene (opaque layers + smoke + UI)", 12)
p2 = viz.titled(colorize(bad), "back to front, early-z: %.1f fragments/pixel" % (bad.sum() / cov), 12)
p3 = viz.titled(colorize(good), "opaque sorted near to far: %.1f/pixel" % (good.sum() / cov), 12)
# legend
leg = Image.new("RGB", (W, 80), (255, 255, 255)); d = ImageDraw.Draw(leg)
for i in range(W - 40):
    d.line([(20 + i, 14), (20 + i, 30)], fill=tuple((viz.heat(i / (W - 40)) * 255).astype(int)))
for k in (0, 3, 6, 9, 12):
    X = 20 + (W - 40) * k / 12; viz.text(d, (X, 34), str(k) + ("+" if k == 12 else ""), 11, viz.INK, "ma")
viz.text(d, (W // 2, 56), "fragments shaded per pixel", 11, viz.INK, "ma")
row = viz.tile([p1, p2, p3], 3)
out = Image.new("RGB", (row.width, row.height + 90), (245, 246, 249)); out.paste(row, (0, 0)); out.paste(leg, ((row.width - W) // 2, row.height + 4))
viz.save(out, os.path.join(viz.media_dir(__file__), "overdraw-heatmap.png"))
print("back-to-front", bad.sum() / cov, "sorted", good.sum() / cov)
