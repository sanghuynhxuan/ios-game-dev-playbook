#!/usr/bin/env python3
"""CPU reference renders that illustrate the concept pages. numpy + Pillow only.
  python3 render.py out_dir
Writes: materials.png, tonemap.png, falloff.png, fx_layers.gif
The same maths is what the Metal snippets in samples/fx/Lighting.metal and the concept pages use."""
import sys, pathlib
import numpy as np
from PIL import Image, ImageDraw

N = 220
def norm(v): return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)
def dot(a, b): return np.sum(a * b, axis=-1, keepdims=True)

def sphere():
    y, x = np.mgrid[0:N, 0:N]; u = (x - N / 2) / (N * .42); v = -(y - N / 2) / (N * .42)
    r2 = u * u + v * v; mask = r2 <= 1; z = np.sqrt(np.clip(1 - r2, 0, 1))
    return np.stack([u, v, z], -1), mask[..., None]

NRM, MASK = sphere()
V = np.array([0, 0, 1.0]); L = norm(np.array([-0.5, 0.6, 0.65]))
SUN = np.array([3.0, 2.8, 2.5])

def env(r):                           # tiny sky: bright sky, dark ground, sun spot
    t = np.clip(r[..., 1:2] * .5 + .5, 0, 1)
    sky = np.array([1.1, 1.1, 1.15]) * t ** 1.5 + np.array([.12, .1, .08]) * (1 - t)
    return sky + SUN * np.clip(dot(r, L), 0, 1) ** 200

def fresnel(f0, cos): return f0 + (1 - f0) * np.clip(1 - cos, 0, 1) ** 5

def ggx_d(nh, a): a2 = a * a; d = nh * nh * (a2 - 1) + 1; return a2 / (np.pi * d * d)
def smith_g(nl, nv, a):
    k = (a + 1) ** 2 / 8; return (nl / (nl * (1 - k) + k)) * (nv / (nv * (1 - k) + k))

def shade_pbr(albedo, metal, rough):
    n = NRM; h = norm(L + V); nl = np.clip(dot(n, L), 0, 1); nv = np.clip(dot(n, V), 1e-3, 1)
    nh = np.clip(dot(n, h), 0, 1); vh = np.clip(dot(V * np.ones_like(n), h), 0, 1)
    a = max(rough * rough, 1e-3); f0 = 0.04 * (1 - metal) + np.array(albedo) * metal
    F = fresnel(f0, vh); spec = ggx_d(nh, a) * smith_g(nl, nv, a) * F / (4 * nl * nv + 1e-4)
    diff = (1 - F) * (1 - metal) * np.array(albedo) / np.pi
    r = norm(2 * dot(n, V) * n - V)                      # mirror direction for ambient reflection
    amb = fresnel(f0, nv) * env(r) * (1 - rough * .7)
    return (diff + spec) * SUN * nl + amb + np.array(albedo) * .04 * (1 - metal)

def lambert(): return np.array([.8, .35, .25]) * np.clip(dot(NRM, L), 0, 1) * SUN / np.pi * 1.4 + .02
def phong():
    h = norm(L + V); return lambert() + .5 * np.clip(dot(NRM, h), 0, 1) ** 48 * SUN
def gold(): return shade_pbr((1, .78, .34), 1.0, .25)
def ceramic(): return shade_pbr((.1, .55, .55), 0.0, .12)
def rubber(): return shade_pbr((.15, .15, .17), 0.0, .85)
def velvet():
    nl = dot(NRM, L); wrap = np.clip((nl + .5) / 1.5, 0, 1); nv = np.clip(dot(NRM, V), 0, 1)
    sheen = (1 - nv) ** 3 * np.array([.9, .5, .9])
    return np.array([.35, .05, .25]) * wrap * SUN / np.pi * 1.2 + sheen * (.4 + .6 * np.clip(nl, 0, 1)) + .01
def ice():
    nl = dot(NRM, L); wrap = np.clip((nl + .4) / 1.4, 0, 1); nv = np.clip(dot(NRM, V), 0, 1)
    back = np.clip(dot(V * np.ones_like(NRM), -norm(L + NRM * .3)), 0, 1) ** 3      # light leaking through
    base = np.array([.55, .8, .95]) * (wrap * .5 + back * 1.2) * SUN / 2
    r = norm(2 * dot(NRM, V) * NRM - V)
    return base + fresnel(.03, nv) * env(r) * 2 + .02
def toon():
    nl = dot(NRM, L); band = np.where(nl > .55, 1.0, np.where(nl > .1, .6, .28))     # 3 hard bands
    nv = np.clip(dot(NRM, V), 0, 1); rim = np.where(nv < .28, 1.0, 0.0) * np.clip(nl + .6, 0, 1)
    col = np.array([.95, .55, .2]) * band + rim * np.array([1, .9, .6]) * .8
    edge = np.where(nv < .1, 0.0, 1.0); return col * edge
def emissive(): return np.array([1.0, .45, .1]) * 4 * (.4 + .6 * NRM[..., 2:3])

def aces(x):
    a, b, c, d, e = 2.51, .03, 2.43, .59, .14; return np.clip((x * (a * x + b)) / (x * (c * x + d) + e), 0, 1)
def blur(img, rad):
    k = np.exp(-(np.arange(-3 * rad, 3 * rad + 1) ** 2) / (2 * rad * rad)); k /= k.sum(); out = img
    for ax in (0, 1): out = np.apply_along_axis(lambda m: np.convolve(m, k, mode="same"), ax, out)
    return out
def to_img(lin, bg=(.07, .07, .09)):
    out = np.where(MASK, lin, np.array(bg)); return (np.clip(out, 0, 1) ** (1 / 2.2) * 255).astype(np.uint8)

def materials(out):
    items = [("Lambert", lambert), ("Blinn-Phong", phong), ("PBR gold", gold), ("PBR ceramic", ceramic),
             ("PBR rubber", rubber), ("Velvet (sheen)", velvet), ("Ice (wrap+leak)", ice), ("Toon (bands+rim)", toon)]
    sheet = Image.new("RGB", (N * 4, (N + 22) * 2), (18, 18, 22)); d = ImageDraw.Draw(sheet)
    for i, (name, fn) in enumerate(items):
        img = Image.fromarray(to_img(aces(fn()))); x, y = (i % 4) * N, (i // 4) * (N + 22)
        sheet.paste(img, (x, y)); d.text((x + 8, y + N + 4), name, fill=(230, 230, 230))
    sheet.save(out / "materials.png")

def tonemap(out):
    """One saturated orange emitter at rising intensity: hard clip shifts hue to yellow-white,
    ACES keeps a long warm roll-off, and a hue-preserving cap keeps the colour exactly."""
    w, h = 640, 60; ints = np.linspace(.2, 8, w); base = np.array([1.0, .35, .08])
    hdr = ints[None, :, None] * base[None, None, :] * np.ones((h, 1, 1))
    clip = np.clip(hdr, 0, 1)
    reinhard = hdr / (1 + hdr)
    cap = hdr * np.minimum(1, 1.0 / np.maximum(hdr.max(-1, keepdims=True), 1e-4))   # scale by max channel
    rows = [("hard clip", clip), ("Reinhard", reinhard), ("ACES filmic", aces(hdr)), ("hue-preserving cap", cap)]
    sheet = Image.new("RGB", (w, (h + 18) * 4), (18, 18, 22)); d = ImageDraw.Draw(sheet)
    for i, (name, a) in enumerate(rows):
        sheet.paste(Image.fromarray((np.clip(a, 0, 1) ** (1 / 2.2) * 255).astype(np.uint8)), (0, i * (h + 18) + 16))
        d.text((6, i * (h + 18) + 2), name + "   (intensity 0.2 to 8, left to right)", fill=(230, 230, 230))
    sheet.save(out / "tonemap.png")

def falloff(out):
    S = 200; y, x = np.mgrid[0:S, 0:S]; px = (x - S / 2) / (S / 2); py = (y - S / 2) / (S / 2)
    dist = np.sqrt(px * px + py * py) * 5.0; rng = 4.0
    inv2 = 1 / (dist * dist + .25)
    win = np.clip(1 - (dist / rng) ** 4, 0, 1) ** 2 / (dist * dist + 1)
    lin = np.clip(1 - dist / rng, 0, 1)
    ang = np.degrees(np.arctan2(py, px + 1.6)); cone = np.clip((np.cos(np.radians(np.abs(ang))) - np.cos(np.radians(34))) /
                                                               (np.cos(np.radians(18)) - np.cos(np.radians(34)) + 1e-6), 0, 1)
    spot = cone * cone * (3 - 2 * cone) * (1 / (np.sqrt((px + 1.6) ** 2 + py ** 2) * 5 + 1) ** 2) * 4
    tiles = [("inverse square (infinite tail)", inv2 / inv2.max()), ("windowed, range 4 (cheap to cull)", win / win.max()),
             ("linear (flat, fake)", lin), ("spot: smoothstep cone x falloff", spot / spot.max())]
    sheet = Image.new("RGB", (S * 4, S + 20), (18, 18, 22)); d = ImageDraw.Draw(sheet)
    for i, (name, a) in enumerate(tiles):
        g = (np.clip(a, 0, 1) ** (1 / 2.2) * 255).astype(np.uint8); sheet.paste(Image.fromarray(g).convert("RGB"), (i * S, 20))
        d.text((i * S + 4, 4), name, fill=(230, 230, 230))
    sheet.save(out / "falloff.png")

def fx_layers(out):
    """The same hit drawn two ways: left = one flat dot, right = layered (core, ring, sparks, smoke, ground light)."""
    S = 180; frames = []; rng = np.random.default_rng(7); n = 26
    ang = rng.uniform(0, 2 * np.pi, n); spd = rng.uniform(.5, 1.4, n); size = rng.uniform(.012, .03, n)
    for f in range(24):
        t = f / 23; img = np.zeros((S, S * 2, 3))
        y, x = np.mgrid[0:S, 0:S]; u = (x - S / 2) / (S / 2); v = (y - S / 2) / (S / 2)
        r = np.sqrt(u * u + v * v)
        # left: flat dot
        dot_ = (r < .25 * (1 - t) + .02).astype(float)[..., None] * np.array([1, .7, .2]); img[:, :S] = dot_
        # right: layers. Each layer is (S,S,1) * colour so they add in linear HDR.
        c = lambda a, col: a[..., None] * np.array(col)
        core = c(np.exp(-(r / (.10 + .12 * t)) ** 2) * (1 - t) ** 1.5, [3, 2.4, 1.2])
        ring = c(np.exp(-((r - (.12 + .8 * t)) / .035) ** 2) * (1 - t) ** 2, [1.6, 1.1, .5])
        smoke = c(np.exp(-(r / (.25 + .5 * t)) ** 2) * np.clip(t * 2, 0, 1) * (1 - t) * .5, [.35, .3, .3])
        ground = c(np.exp(-((u / .9) ** 2 + ((v - .55) / .12) ** 2)) * (1 - t) ** 2 * .8, [1.0, .6, .25])
        total = core + ring + smoke + ground
        for i in range(n):
            d = spd[i] * t * (1.2 - .6 * t); px, py = np.cos(ang[i]) * d, np.sin(ang[i]) * d + .35 * t * t
            total += (np.exp(-(((u - px) ** 2 + (v - py) ** 2) / size[i] ** 2)) * (1 - t))[..., None] * np.array([2, 1.4, .5])
        img[:, S:] = total
        frames.append(Image.fromarray((aces(img) ** (1 / 2.2) * 255).astype(np.uint8)))
    frames[0].save(out / "fx_layers.gif", save_all=True, append_images=frames[1:], duration=60, loop=0, optimize=True)

if __name__ == "__main__":
    o = pathlib.Path(sys.argv[1]); o.mkdir(parents=True, exist_ok=True)
    materials(o); tonemap(o); falloff(o); fx_layers(o); print("wrote", sorted(p.name for p in o.iterdir()))
