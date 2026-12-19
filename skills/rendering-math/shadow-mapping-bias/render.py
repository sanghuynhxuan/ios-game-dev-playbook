"""CPU shadow map comparison on a sphere resting on a ground plane: no bias, too much bias, slope scaled + PCF."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
from PIL import Image
import viz

W = 340
RES, EXT = 96, 4.6                # shadow map resolution and half extent in world units
TEXEL = 2 * EXT / RES
C, R = np.array([0.0, 1.0, 0.0]), 1.0
Ltl = np.array([-0.8, 0.5, -0.25]); Ltl /= np.linalg.norm(Ltl)      # direction TO the light
D = -Ltl                                                         # light travel direction
ex = np.cross(D, [0, 1, 0]); ex /= np.linalg.norm(ex); ey = np.cross(ex, D)

def sphere_t(o, d):
    oc = o - C
    b = np.einsum("...i,...i", oc, d); c = np.einsum("...i,...i", oc, oc) - R * R
    disc = b * b - c
    t = -b - np.sqrt(np.maximum(disc, 0))
    return np.where(disc > 0, t, np.inf)

# shadow map: depth along D of the first hit, one ray per texel center
g = (np.arange(RES) + 0.5) * TEXEL - EXT
sx, sy = np.meshgrid(g, g)
org = sx[..., None] * ex + sy[..., None] * ey
t_ground = -org[..., 1] / D[1]
t_sph = sphere_t(org - 10 * D * 0, np.broadcast_to(D, org.shape))
smap = np.minimum(t_ground, t_sph)

# camera
az, el = np.radians(20), np.radians(40)
cam = np.array([np.sin(az) * np.cos(el), np.sin(el), np.cos(az) * np.cos(el)])
f = -cam; right = np.cross(f, [0, 1, 0]); right /= np.linalg.norm(right); up = np.cross(right, f)
ys, xs = np.mgrid[0:W, 0:W]
u = ((xs + 0.5) / W * 2 - 1) * 3.4; v = (1 - (ys + 0.5) / W * 2) * 3.4
o = cam * 30 + u[..., None] * right + v[..., None] * up
fd = np.broadcast_to(f, o.shape)
t_s = sphere_t(o, fd)
t_g = np.where(fd[..., 1] < 0, -o[..., 1] / fd[..., 1], np.inf)
P_g = o + t_g[..., None] * fd
ground_ok = (np.abs(P_g[..., 0]) < 4.4) & (np.abs(P_g[..., 2]) < 4.4)
t_g = np.where(ground_ok, t_g, np.inf)
hit_s = t_s < t_g
hit_g = (t_g < t_s) & np.isfinite(t_g)
P = o + np.where(hit_s, t_s, np.where(hit_g, t_g, 0))[..., None] * fd
Nrm = np.where(hit_s[..., None], (P - C) / R, np.array([0.0, 1.0, 0.0]))
ndl = np.einsum("...i,i", Nrm, Ltl)
hit = hit_s | hit_g

# ground truth shadow: ray toward the light hits the sphere (for ground points); sphere points: facing away is "shadowed"
ts = sphere_t(P + 1e-3 * Nrm, np.broadcast_to(Ltl, P.shape))
truth_shadow = np.where(hit_s, ndl <= 0, np.isfinite(ts) & (ts > 0))

def lookup(Pw, bias, k):
    s_ = Pw @ ex; t_ = Pw @ ey; dep = Pw @ D
    lit = np.zeros(Pw.shape[:-1]); n = 0
    for dx in range(-k, k + 1):
        for dy in range(-k, k + 1):
            ix = np.floor((s_ + EXT) / TEXEL + dx).astype(int); iy = np.floor((t_ + EXT) / TEXEL + dy).astype(int)
            ok = (ix >= 0) & (ix < RES) & (iy >= 0) & (iy < RES)
            sd = np.where(ok, smap[np.clip(iy, 0, RES - 1), np.clip(ix, 0, RES - 1)], np.inf)
            lit += (dep - bias <= sd); n += 1
    return lit / n

def render(bias_fn, k):
    cos_t = np.clip(ndl, 1e-3, 1)
    bias = bias_fn(cos_t)
    lit = lookup(P, bias, k)
    shade = np.where(ndl > 0, ndl, 0) * lit
    base = np.where(hit_s[..., None], np.array([0.85, 0.5, 0.3]), np.array([0.82, 0.84, 0.88]))
    chk = ((np.floor(P[..., 0] * 1.0) + np.floor(P[..., 2] * 1.0)) % 2) * 0.07
    base = np.where(hit_g[..., None], base - chk[..., None], base)
    col = base * (0.28 + 0.72 * shade[..., None])
    img = np.where(hit[..., None], col, 0.97)
    wrong = np.sum(hit & (ndl > 0) & ((lit < 0.5) != truth_shadow)) / max(1, np.sum(hit & (ndl > 0)))
    return viz.to_img(img), wrong

def slope_bias(k):
    def f(cos_t):
        tan_t = np.minimum(np.sqrt(1 - cos_t ** 2) / cos_t, 10)
        return 0.002 + k * TEXEL * tan_t
    return f

pa, wa = render(lambda c: np.zeros_like(c), 0)
pb, wb = render(lambda c: np.full_like(c, 0.8), 0)
pc, wc = render(slope_bias(0.6), 0)
pd, wd = render(slope_bias(1.8), 1)
out = viz.tile([pa, pb, pc, pd], 2, [
    "bias 0: acne (%.0f%% of lit pixels wrong)" % (wa * 100),
    "constant bias 0.8: shadow starts late (peter panning)",
    "slope scaled bias k=0.6, 1 tap (%.1f%% wrong)" % (wc * 100),
    "slope bias k=1.8 + PCF 3x3 (%.1f%% wrong)" % (wd * 100)], size=13)
viz.save(out, os.path.join(viz.media_dir(__file__), "shadow-bias.png"))
print(wa, wb, wc, wd)
