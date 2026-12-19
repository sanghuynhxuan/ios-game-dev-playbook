"""CPU reference of the Swift noise functions (same hash, same maths) as a contact sheet of 6 noises."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
import viz

M = np.uint32
def hash2(x, y, seed):
    x = x.astype(np.int64) & 0xFFFFFFFF; y = y.astype(np.int64) & 0xFFFFFFFF
    h = ((x * 0x27d4eb2d) & 0xFFFFFFFF) ^ ((y * 0x165667b1) & 0xFFFFFFFF) ^ ((seed * 0x9e3779b1) & 0xFFFFFFFF)
    h ^= h >> 15; h = (h * 0x85ebca6b) & 0xFFFFFFFF
    h ^= h >> 13; h = (h * 0xc2b2ae35) & 0xFFFFFFFF
    h ^= h >> 16
    return h
def rand01(x, y, s): return (hash2(x, y, s) >> 8) / float(1 << 24)
def quintic(t): return t * t * t * (t * (t * 6 - 15) + 10)
def value(x, y, s=0):
    xi, yi = np.floor(x).astype(np.int64), np.floor(y).astype(np.int64); fx, fy = x - xi, y - yi; u, v = quintic(fx), quintic(fy)
    a, b, c, d = rand01(xi, yi, s), rand01(xi + 1, yi, s), rand01(xi, yi + 1, s), rand01(xi + 1, yi + 1, s)
    return (a + (b - a) * u) * (1 - v) + (c + (d - c) * u) * v
G = np.array([[1, 0], [-1, 0], [0, 1], [0, -1], [.7071, .7071], [-.7071, .7071], [.7071, -.7071], [-.7071, -.7071]])
def grad(x, y, s): return G[(hash2(x, y, s) & 7).astype(int)]
def perlin(x, y, s=0):
    xi, yi = np.floor(x).astype(np.int64), np.floor(y).astype(np.int64); fx, fy = x - xi, y - yi
    def d(ox, oy):
        g = grad(xi + ox, yi + oy, s); return g[..., 0] * (fx - ox) + g[..., 1] * (fy - oy)
    u, v = quintic(fx), quintic(fy)
    return ((d(0, 0) + (d(1, 0) - d(0, 0)) * u) * (1 - v) + (d(0, 1) + (d(1, 1) - d(0, 1)) * u) * v) * 1.414
def simplex(x, y, s=0):
    F2, G2 = 0.3660254, 0.2113249
    t0 = (x + y) * F2; i, j = np.floor(x + t0).astype(np.int64), np.floor(y + t0).astype(np.int64)
    t = (i + j) * G2; x0, y0 = x - (i - t), y - (j - t)
    i1 = (x0 > y0).astype(np.int64); j1 = 1 - i1
    x1, y1 = x0 - i1 + G2, y0 - j1 + G2; x2, y2 = x0 - 1 + 2 * G2, y0 - 1 + 2 * G2
    def corner(dx, dy, gi, gj):
        tt = 0.5 - dx * dx - dy * dy; g = grad(gi, gj, s); tt2 = np.where(tt < 0, 0, tt) ** 2
        return tt2 * tt2 * (g[..., 0] * dx + g[..., 1] * dy)
    return 70 * (corner(x0, y0, i, j) + corner(x1, y1, i + i1, j + j1) + corner(x2, y2, i + 1, j + 1))
def fbm(x, y, octaves=5, base=perlin, seed=0):
    amp, freq, sm, nm = 1.0, 1.0, 0, 0
    for o in range(octaves):
        sm = sm + amp * base(x * freq, y * freq, seed + o * 101); nm += amp; amp *= .5; freq *= 2
    return sm / nm
def warped(x, y, k=1.5):
    qx, qy = fbm(x, y, 4, seed=11), fbm(x + 5.2, y + 1.3, 4, seed=29)
    return fbm(x + k * qx, y + k * qy, 5)

N = 220
ys, xs = np.mgrid[0:N, 0:N] / N * 6.0
def norm(a, lo, hi): return np.clip((a - lo) / (hi - lo), 0, 1)
fields = [norm(value(xs, ys), 0, 1), norm(perlin(xs, ys), -1, 1), norm(simplex(xs, ys), -1, 1),
          norm(fbm(xs, ys), -.7, .7), norm(warped(xs, ys), -.7, .7)]
ridged = 1 - np.abs(fbm(xs, ys, 5)) * 2.2
fields.append(np.clip(ridged, 0, 1) ** 2)
imgs = [viz.to_img(np.stack([f] * 3, -1)) for f in fields]
titles = ["value", "perlin (gradient)", "simplex", "fbm (5 octaves)", "domain warp", "ridged fbm (1 - |n|)"]
viz.save(viz.tile(imgs, 3, titles, size=12), os.path.join(viz.media_dir(__file__), "noise-sheet.png"))
