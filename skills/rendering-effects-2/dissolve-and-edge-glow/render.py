#!/usr/bin/env python3
"""CPU render for dissolve-and-edge-glow across 4 dissolve stages."""
import os
import sys

sys.dont_write_bytecode = True

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def load_font(size):
    for path in (
        "/System/Library/Fonts/Helvetica.ttc",
        "/System/Library/Fonts/HelveticaNeue.ttc",
    ):
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size=size)
            except OSError:
                pass
    return ImageFont.load_default(size=size)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / max(e1 - e0, 1e-6), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def hash2(ix, iy, seed):
    s_term = np.uint32((int(seed) * 1274126177) & 0xFFFFFFFF)
    with np.errstate(over="ignore"):
        h = (ix.astype(np.uint32) * np.uint32(374761393)
             + iy.astype(np.uint32) * np.uint32(668265263)
             + s_term)
        h = (h ^ (h >> np.uint32(13))) * np.uint32(1274126177)
        h = h ^ (h >> np.uint32(16))
    return (h & np.uint32(0x00FFFFFF)).astype(np.float32) / float(0x00FFFFFF)


def value_noise_2d(x, y, seed=1337):
    fx = np.floor(x)
    fy = np.floor(y)
    ix = fx.astype(np.int32)
    iy = fy.astype(np.int32)
    tx = x - fx
    ty = y - fy
    ux = tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0)
    uy = ty * ty * ty * (ty * (ty * 6.0 - 15.0) + 10.0)
    a = hash2(ix, iy, seed)
    b = hash2(ix + 1, iy, seed)
    c = hash2(ix, iy + 1, seed)
    d = hash2(ix + 1, iy + 1, seed)
    return (a + (b - a) * ux) * (1.0 - uy) + (c + (d - c) * ux) * uy


def fbm_2d(x, y, octaves=5, seed=1337):
    amp = 1.0
    freq = 1.0
    total = np.zeros_like(x, dtype=np.float32)
    norm = 0.0
    for i in range(octaves):
        total += amp * value_noise_2d(x * freq, y * freq, seed + i * 97)
        norm += amp
        freq *= 2.04
        amp *= 0.52
    return np.clip(total / norm, 0.0, 1.0)


def aces_filmic(hdr):
    c = np.maximum(hdr, 0.0)
    num = c * (2.51 * c + 0.03)
    den = c * (2.43 * c + 0.59) + 0.14
    return np.clip(num / den, 0.0, 1.0)


def separable_blur(img, radius=7, sigma=3.0):
    xs = np.arange(-radius, radius + 1, dtype=np.float32)
    k = np.exp(-0.5 * (xs / sigma) ** 2)
    k /= np.sum(k)
    h, w, ch = img.shape
    tmp = np.zeros_like(img)
    pad_x = np.pad(img, ((0, 0), (radius, radius), (0, 0)), mode="edge")
    for i, weight in enumerate(k):
        tmp += pad_x[:, i : i + w, :] * weight
    out = np.zeros_like(img)
    pad_y = np.pad(tmp, ((radius, radius), (0, 0), (0, 0)), mode="edge")
    for i, weight in enumerate(k):
        out += pad_y[i : i + h, :, :] * weight
    return out


def render_shield_base(w, h):
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    u = (xs + 0.5) / w * 2.0 - 1.0
    v = 1.0 - (ys + 0.5) / h * 2.0
    aspect = w / float(h)
    u *= aspect

    # Shield / medallion sphere with metallic rim and inner heraldic ring
    r2 = u * u + v * v
    rad = 0.78
    hit = r2 <= rad * rad
    z = np.sqrt(np.maximum(rad * rad - r2, 0.0))
    nx = u / rad
    ny = v / rad
    nz = z / rad
    n = np.stack([nx, ny, nz], axis=-1)

    r_norm = np.sqrt(r2) / rad
    # Ornate rim + cobalt enamel center + gold boss
    is_gold_rim = (r_norm > 0.82) | (r_norm < 0.22) | ((np.abs(u) < 0.055) & (r_norm < 0.82)) | ((np.abs(v) < 0.055) & (r_norm < 0.82))
    albedo = np.where(
        is_gold_rim[..., None],
        np.array([0.82, 0.62, 0.26], dtype=np.float32),
        np.array([0.16, 0.34, 0.58], dtype=np.float32),
    )

    light = np.array([0.52, 0.64, 0.56], dtype=np.float32)
    light /= np.linalg.norm(light)
    view = np.array([0.0, 0.0, 1.0], dtype=np.float32)
    half_v = light + view
    half_v /= np.linalg.norm(half_v)

    ndotl = np.clip(np.sum(n * light[None, None, :], axis=-1), 0.0, 1.0)
    ndoth = np.clip(np.sum(n * half_v[None, None, :], axis=-1), 0.0, 1.0)
    spec_pow = np.where(is_gold_rim, 48.0, 20.0)
    spec_str = np.where(is_gold_rim, 0.85, 0.35)
    spec = np.power(ndoth, spec_pow) * spec_str

    fres = np.power(1.0 - np.clip(nz, 0.0, 1.0), 3.0) * 0.22
    lit = albedo * (0.14 + 0.88 * ndotl[..., None]) + spec[..., None] * np.array([1.0, 0.94, 0.82]) + fres[..., None] * np.array([0.45, 0.65, 0.95])

    # Subtle radial backdrop
    bg_rad = np.clip(np.sqrt(u * u + v * v), 0.0, 1.6)
    bg = np.array([0.07, 0.08, 0.12], dtype=np.float32) * (1.25 - 0.35 * bg_rad[..., None])

    # Procedural noise stretched slightly radially so burn feels organic
    noise = fbm_2d(u * 3.6 + 4.2, v * 3.6 + 1.9, octaves=5, seed=2026)
    # Normalize noise over disk so dissolve spans 0..1 cleanly
    disk_vals = noise[hit]
    lo, hi = np.percentile(disk_vals, 2), np.percentile(disk_vals, 98)
    noise = np.clip((noise - lo) / max(hi - lo, 1e-5), 0.0, 1.0)

    return hit, lit, bg, noise


def render_stage(hit, lit, bg, noise, progress):
    edge_w = 0.085
    char_w = 0.045
    total_band = edge_w + char_w
    cut = progress * (1.0 + total_band) - total_band

    alive = hit & (noise >= cut)
    dist = np.maximum(noise - cut, 0.0)

    glow = np.where(alive, 1.0 - smoothstep(0.0, edge_w, dist), 0.0)
    char_enter = smoothstep(edge_w * 0.72, edge_w, dist)
    char_exit = 1.0 - smoothstep(edge_w, edge_w + char_w, dist)
    char_f = np.where(alive, char_enter * char_exit, 0.0)

    char_tint = np.array([0.05, 0.04, 0.035], dtype=np.float32)
    surface = lit * (1.0 - char_f[..., None] * 0.85) + char_tint * (char_f[..., None] * 0.85)

    core_hdr = np.array([13.0, 6.2, 1.6], dtype=np.float32)
    outer_hdr = np.array([6.0, 1.05, 0.08], dtype=np.float32)
    g2 = (glow * glow)[..., None]
    ember = outer_hdr * (1.0 - g2) + core_hdr * g2

    emissive = ember * glow[..., None]
    hdr_scene = np.where(alive[..., None], surface * (1.0 - glow[..., None] * 0.65) + emissive, bg)

    # Small HDR bloom pass over the glowing edge only so embers radiate heat
    bloom = separable_blur(emissive, radius=7, sigma=3.2) * 0.42
    hdr_final = hdr_scene + bloom

    ldr = aces_filmic(hdr_final)
    srgb = np.power(np.clip(ldr, 0.0, 1.0), 1.0 / 2.2)
    kept_pct = 100.0 * float(np.sum(alive)) / max(1.0, float(np.sum(hit)))
    return (srgb * 255.0 + 0.5).astype(np.uint8), kept_pct


def main():
    pw, ph = 260, 260
    hit, lit, bg, noise = render_shield_base(pw, ph)
    stages = [0.15, 0.40, 0.65, 0.85]

    margin = 18
    gap = 14
    top_bar = 54
    bot_bar = 44
    W = margin * 2 + pw * 4 + gap * 3
    H = top_bar + ph + bot_bar

    canvas = Image.new("RGB", (W, H), (14, 16, 23))
    draw = ImageDraw.Draw(canvas)

    f_title = load_font(19)
    f_sub = load_font(13)
    f_cap = load_font(12)

    draw.text((margin, 12), "Procedural Noise Dissolve, Charred Rim & HDR ACES Edge Glow", fill=(238, 240, 246), font=f_title)

    for idx, prog in enumerate(stages):
        arr, kept_pct = render_stage(hit, lit, bg, noise, prog)
        x0 = margin + idx * (pw + gap)
        y0 = top_bar
        canvas.paste(Image.fromarray(arr, mode="RGB"), (x0, y0))
        draw.rectangle([x0 - 1, y0 - 1, x0 + pw, y0 + ph], outline=(58, 62, 78), width=1)
        draw.text((x0 + 2, y0 - 20), f"progress = {prog:.2f}", fill=(250, 200, 130), font=f_sub)
        draw.text((x0 + 2, y0 + ph + 8), f"Remaining surface: {kept_pct:.1f}%", fill=(155, 165, 188), font=f_cap)

    out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "dissolve.png")
    canvas.save(out_path, optimize=True)
    print(f"Wrote {out_path} ({os.path.getsize(out_path) // 1024} KB)")


if __name__ == "__main__":
    main()
