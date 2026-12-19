"""CPU ray-cast of a lit sphere: smooth, correct normal map, and flipped-green normal map."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
from PIL import Image
import viz

N = 300
ys, xs = np.mgrid[0:N, 0:N]
x = (xs + 0.5) / N * 2.6 - 1.3
y = 1.3 - (ys + 0.5) / N * 2.6
r2 = x * x + y * y
inside = r2 < 1
z = np.sqrt(np.clip(1 - r2, 0, 1))
nrm = np.stack([x, y, z], -1)

phi = np.arctan2(nrm[..., 2], nrm[..., 0])
theta = np.arcsin(np.clip(nrm[..., 1], -1, 1))
u = 0.5 - phi / (2 * np.pi)
v = 0.5 + theta / np.pi
T = np.stack([np.sin(phi), np.zeros_like(phi), -np.cos(phi)], -1)
B = np.stack([-np.sin(theta) * np.cos(phi), np.cos(theta), -np.sin(theta) * np.sin(phi)], -1)

# height field: a grid of round bumps, one per cell of NU x NV cells. Slopes per world unit:
# along T the arc length is 2 pi cos(theta) du, along B it is pi dv.
A, NU, NV = 0.05, 16, 8
def slopes(uu, vv, cos_t):
    fu = (uu * NU) % 1.0 - 0.5
    fv = (vv * NV) % 1.0 - 0.5
    h = A * np.exp(-(fu * fu + fv * fv) / 0.04)
    dh_du = h * (-2 * fu / 0.04) * NU
    dh_dv = h * (-2 * fv / 0.04) * NV
    return dh_du / (2 * np.pi * np.maximum(cos_t, 0.05)), dh_dv / np.pi
dh_ds, dh_dt = slopes(u, v, np.cos(theta))
STR = 1.0
def tangent_normal(flip):
    n = np.stack([-dh_ds * STR, -dh_dt * STR * (-1 if flip else 1), np.ones_like(dh_ds)], -1)
    return n / np.linalg.norm(n, axis=-1, keepdims=True)

def shade(n_world):
    L = np.array([-0.35, 0.6, 0.72]); L /= np.linalg.norm(L)
    Vv = np.array([0, 0, 1.0]); H = L + Vv; H /= np.linalg.norm(H)
    diff = np.clip(n_world @ L, 0, 1)
    spec = np.clip(n_world @ H, 0, 1) ** 40
    col = 0.10 + 0.78 * diff + 0.25 * spec
    img = np.ones((N, N, 3)) * 0.96
    base = np.array([0.80, 0.55, 0.38])
    img[inside] = np.clip(col[inside, None] * base + 0.25 * spec[inside, None], 0, 1)
    return viz.to_img(img)

def world(ts):
    return ts[..., 0:1] * T + ts[..., 1:2] * B + ts[..., 2:3] * nrm

smooth = shade(nrm)
good = shade(world(tangent_normal(False)))
bad = shade(world(tangent_normal(True)))
# the normal map as seen in texture space (u right, v up)
mu, mv = np.meshgrid(np.linspace(0, 1, N), np.linspace(1, 0, N))
ds2, dt2 = slopes(mu, mv, 1.0)
nm = np.stack([-ds2, -dt2, np.ones_like(mu)], -1)
nm /= np.linalg.norm(nm, axis=-1, keepdims=True)
mapimg = viz.to_img(nm * 0.5 + 0.5)
out = viz.tile([smooth, good, bad, mapimg], 4,
               ["no normal map", "normal map (green up)", "same map, green flipped", "the map (RGB)"], size=14)
viz.save(out, os.path.join(viz.media_dir(__file__), "sphere-normal-map.png"))
