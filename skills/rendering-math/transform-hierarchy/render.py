"""2D illustration of composition order and a parent/child chain. numpy + Pillow."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
from PIL import Image, ImageDraw
import viz

def T(x, y): return np.array([[1, 0, x], [0, 1, y], [0, 0, 1.0]])
def R(a): c, s = np.cos(a), np.sin(a); return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1.0]])
def S(k): return np.diag([k, k, 1.0])

SCALE, OX, OY, SIZE = 42, 40, 300, (420, 340)

def px(p): return (OX + p[0] * SCALE, OY - p[1] * SCALE)
def to_w(M, pts): return [(M @ np.array([x, y, 1.0]))[:2] for x, y in pts]

def base(title):
    img = Image.new("RGB", SIZE, (255, 255, 255)); d = ImageDraw.Draw(img)
    for i in range(0, 9):
        d.line([px((i, -0.5)), px((i, 7))], fill=viz.GRID); d.line([px((-0.5, i)), px((9, i))], fill=viz.GRID)
    d.line([px((0, 0)), px((8.5, 0))], fill=viz.GRAY, width=2); d.line([px((0, 0)), px((0, 6.8))], fill=viz.GRAY, width=2)
    viz.text(d, (SIZE[0] // 2, 8), title, 14, viz.INK, "ma")
    return img, d

def square(d, M, col, label=None):
    pts = to_w(M, [(0, 0), (1.5, 0), (1.5, 1), (0, 1)])
    d.polygon([px(p) for p in pts], outline=col, fill=tuple(int(c * 0.25 + 191) for c in col))
    d.line([px(pts[0]), px(pts[1])], fill=viz.RED, width=3)    # local X axis
    d.line([px(pts[0]), px(pts[3])], fill=viz.GREEN, width=3)  # local Y axis
    if label: viz.text(d, px(pts[2]), label, 12, col, "lb")

a = np.radians(60)
img1, d1 = base("T(4,1) * R(60): rotate, then move")
square(d1, np.eye(3), viz.GRAY, "original"); square(d1, T(4, 1) @ R(a), viz.BLUE)
img2, d2 = base("R(60) * T(4,1): move, then orbit origin")
square(d2, np.eye(3), viz.GRAY, "original"); square(d2, R(a) @ T(4, 1), viz.ORANGE)
d2.arc([px((-4, 4))[0], px((-4, 4))[1], px((4, -4))[0], px((4, -4))[1]], -60, 0, fill=viz.GRAY)

# 3-link arm
img3, d3 = base("Parent / child / grandchild")
root = T(1.5, 1.2) @ R(np.radians(20))
elbow = root @ T(2.6, 0) @ R(np.radians(50))
wrist = elbow @ T(2.2, 0) @ R(np.radians(-70))
pts = [root, elbow, wrist, wrist @ T(1.6, 0)]
cols = [viz.BLUE, viz.GREEN, viz.ORANGE]
for i in range(3):
    d3.line([px((m @ np.array([0, 0, 1.0]))[:2]) for m in pts[i:i + 2]], fill=cols[i], width=6)
for m, nm in zip(pts[:3], ["root", "child", "grandchild"]):
    c = px((m @ np.array([0, 0, 1.0]))[:2]); d3.ellipse([c[0] - 6, c[1] - 6, c[0] + 6, c[1] + 6], fill=viz.INK)
    viz.text(d3, (c[0] + 10, c[1] + 8), nm, 12, viz.INK, "la")
viz.text(d3, (SIZE[0] // 2, SIZE[1] - 12), "world(child) = world(root) * local(child)", 12, viz.INK, "ms")

out = viz.tile([img1, img2, img3], 3)
viz.save(out, os.path.join(viz.media_dir(__file__), "composition-order.png"))
