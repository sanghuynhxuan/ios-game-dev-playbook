#!/usr/bin/env python3
"""CPU render for water-surface: angled shore scene + Beer-Lambert & Fresnel plots."""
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


def hash2(ix, iz, seed):
    s_term = np.uint32((int(seed) * 1274126177) & 0xFFFFFFFF)
    with np.errstate(over="ignore"):
        h = (ix.astype(np.uint32) * np.uint32(374761393)
             + iz.astype(np.uint32) * np.uint32(668265263)
             + s_term)
        h = (h ^ (h >> np.uint32(13))) * np.uint32(1274126177)
        h = h ^ (h >> np.uint32(16))
    return (h & np.uint32(0x00FFFFFF)).astype(np.float32) / float(0x00FFFFFF)


def value_noise(x, z, seed=409):
    fx = np.floor(x)
    fz = np.floor(z)
    ix = fx.astype(np.int32)
    iz = fz.astype(np.int32)
    tx = x - fx
    tz = z - fz
    ux = tx * tx * (3.0 - 2.0 * tx)
    uz = tz * tz * (3.0 - 2.0 * tz)
    a = hash2(ix, iz, seed)
    b = hash2(ix + 1, iz, seed)
    c = hash2(ix, iz + 1, seed)
    d = hash2(ix + 1, iz + 1, seed)
    return (a + (b - a) * ux) * (1.0 - uz) + (c + (d - c) * ux) * uz


def render_water_scene(w, h):
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    aspect = w / float(h)
    tan_half = np.tan(np.deg2rad(44.0) * 0.5)
    u = ((xs + 0.5) / w * 2.0 - 1.0) * aspect * tan_half
    v = (1.0 - (ys + 0.5) / h * 2.0) * tan_half

    cam = np.array([0.0, 5.4, -3.2], dtype=np.float32)
    target = np.array([0.0, -0.8, 8.5], dtype=np.float32)
    fwd = target - cam
    fwd /= np.linalg.norm(fwd)
    right = np.cross(np.array([0.0, 1.0, 0.0], dtype=np.float32), fwd)
    right /= np.linalg.norm(right)
    up = np.cross(fwd, right)

    rd = fwd[None, None, :] + u[..., None] * right[None, None, :] + v[..., None] * up[None, None, :]
    rd /= np.linalg.norm(rd, axis=-1, keepdims=True)

    sun_dir = np.array([0.10, 0.34, 0.93], dtype=np.float32)
    sun_dir /= np.linalg.norm(sun_dir)

    # Clear coastal sky with rich blue zenith and bright horizon
    sky_t = np.clip(rd[..., 1] * 2.8, 0.0, 1.0)
    sky_horizon = np.array([0.56, 0.75, 0.92], dtype=np.float32)
    sky_zenith = np.array([0.08, 0.24, 0.56], dtype=np.float32)
    sky = sky_horizon * (1.0 - sky_t[..., None]) + sky_zenith * sky_t[..., None]
    sun_dot = np.clip(np.sum(rd * sun_dir[None, None, :], axis=-1), 0.0, 1.0)
    sky += np.array([1.0, 0.90, 0.65]) * np.power(sun_dot, 36.0)[..., None] * 0.45
    sky += np.array([1.6, 1.4, 1.0]) * np.power(sun_dot, 450.0)[..., None] * 1.8

    # Water plane at y = 0:
    t_water = np.where(rd[..., 1] < -1e-4, -cam[1] / np.minimum(rd[..., 1], -1e-4), 1e6)
    pw = cam[None, None, :] + rd * t_water[..., None]
    wx, wz = pw[..., 0], pw[..., 2]

    # Gentle coastal cove curve
    shore_curve = 0.55 * np.sin(wx * 0.40) + 0.25 * np.cos(wx * 0.92 + 0.6)

    # Intersect sloped beach plane: slopes faster into deep water so shallow->mid->deep all appear in frame
    slope_z = 0.28
    shore_z = 3.2
    denom_bed = rd[..., 1] + slope_z * rd[..., 2]
    t_bed = np.where(denom_bed < -1e-4, (slope_z * shore_z - cam[1] - slope_z * cam[2]) / np.minimum(denom_bed, -1e-4), 1e6)
    pb = cam[None, None, :] + rd * t_bed[..., None]

    # Exact seabed height at water intersection point (gives water depth directly)
    y_bed_at_w = -slope_z * (wz - shore_z) + 0.18 * shore_curve
    water_depth = -y_bed_at_w  # positive where seabed is below y=0

    # Dry beach where water_depth <= 0 and ray hits seabed before horizon
    is_hit = (rd[..., 1] < -0.008) & (t_water < 110.0)
    is_beach = is_hit & (water_depth <= 0.0)

    # Warm sandy beach shading with grain noise and wet-sand darkening near waterline
    sand_n = value_noise(pb[..., 0] * 3.5, pb[..., 2] * 3.5, seed=11) * 0.5 + value_noise(pb[..., 0] * 11.0, pb[..., 2] * 11.0, seed=29) * 0.5
    sand_base = np.array([0.84, 0.72, 0.50], dtype=np.float32) * (0.90 + 0.18 * sand_n[..., None])
    wet_band = 1.0 - smoothstep(-0.40, 0.0, water_depth)
    wet_factor = 1.0 - 0.36 * (1.0 - wet_band)
    beach_col = sand_base * wet_factor[..., None] * 0.90

    # 4 directional Gerstner/sine waves + high-freq micro-ripples for crisp sun glitter
    waves = [
        (0.88, 0.47, 0.14, 5.8, 1.0),
        (0.32, 0.95, 0.09, 3.2, 1.05),
        (-0.45, 0.89, 0.05, 1.9, 1.1),
        (0.75, -0.66, 0.028, 1.05, 1.15),
        (-0.82, -0.57, 0.015, 0.55, 1.2),
        (0.20, -0.98, 0.009, 0.32, 1.3),
    ]
    time = 1.8
    dhdx = np.zeros_like(wx)
    dhdz = np.zeros_like(wx)
    shore_damp = smoothstep(0.0, 0.85, np.maximum(water_depth, 0.0))
    for dx, dz, amp, wl, sp in waves:
        k = 2.0 * np.pi / wl
        omega = np.sqrt(9.81 * k) * sp
        phase = k * (dx * wx + dz * wz) - omega * time
        slope = k * amp * np.cos(phase) * (0.28 + 0.72 * shore_damp)
        dhdx += slope * dx
        dhdz += slope * dz

    dist_fade = 1.0 / (1.0 + 0.0012 * t_water * t_water)
    dhdx *= dist_fade
    dhdz *= dist_fade

    nw = np.stack([-dhdx, np.ones_like(dhdx), -dhdz], axis=-1)
    nw /= np.linalg.norm(nw, axis=-1, keepdims=True)
    v_dir = -rd

    # Beer-Lambert transmittance along slanted refracted path
    depth_pos = np.maximum(water_depth, 0.0)
    path_depth = depth_pos / np.maximum(np.abs(rd[..., 1]), 0.42)
    absorption = np.array([0.45, 0.12, 0.05], dtype=np.float32)
    trans = np.exp(-path_depth[..., None] * absorption[None, None, :])

    # Seabed with bright shallow turquoise scattering transitioning to deep oceanic navy
    caustic = value_noise(wx * 2.8 + dhdx * 3.0, wz * 2.8 + dhdz * 3.0, seed=71)
    seabed_col = np.array([0.84, 0.73, 0.52], dtype=np.float32) * (0.86 + 0.24 * caustic[..., None])
    shallow_tint = np.array([0.04, 0.48, 0.54], dtype=np.float32)
    deep_col = np.array([0.01, 0.05, 0.16], dtype=np.float32)
    scatter = deep_col * (1.0 - trans[..., 1:2]) + shallow_tint * trans[..., 1:2]
    refracted = seabed_col * trans + scatter * (1.0 - trans)

    # Schlick Fresnel + reflected sky (F0 = 0.02)
    ndotv = np.clip(np.sum(nw * v_dir, axis=-1), 0.0, 1.0)
    fresnel = 0.02 + 0.98 * np.power(1.0 - ndotv, 5.0)
    refl = rd - 2.0 * np.sum(rd * nw, axis=-1, keepdims=True) * nw
    refl_t = np.clip(refl[..., 1] * 2.5, 0.0, 1.0)
    refl_sky = sky_horizon * (1.0 - refl_t[..., None]) + sky_zenith * refl_t[..., None]
    water_col = refracted * (1.0 - fresnel[..., None]) + refl_sky * fresnel[..., None]

    # Blinn-Phong sun glitter
    half_v = v_dir + sun_dir[None, None, :]
    half_v /= np.linalg.norm(half_v, axis=-1, keepdims=True)
    ndoth = np.clip(np.sum(nw * half_v, axis=-1), 0.0, 1.0)
    glitter = np.power(ndoth, 200.0) * 5.2 + np.power(ndoth, 32.0) * 0.22
    water_col += np.array([1.0, 0.92, 0.72]) * glitter[..., None]

    # Frothy lacy shoreline depth-fade foam
    foam_depth = 0.75
    prox = 1.0 - smoothstep(0.0, foam_depth, depth_pos)
    fn1 = value_noise(wx * 2.5 + 0.6, wz * 2.5 - 0.4, seed=409)
    fn2 = value_noise(wx * 6.2 - 1.2, wz * 6.2 + 0.9, seed=821)
    fnoise = fn1 * 0.55 + fn2 * 0.45
    wave_line = 0.5 + 0.5 * np.sin(depth_pos * 22.0 - 2.2 + fnoise * 4.0)
    foam = smoothstep(0.42, 0.78, prox * 0.85 + fnoise * 0.45 + wave_line * 0.25 - 0.22)
    foam = np.maximum(foam, smoothstep(0.84, 0.98, prox) * (0.65 + 0.35 * fnoise))
    foam = np.where(water_depth < foam_depth, np.clip(foam, 0.0, 1.0), 0.0)
    water_col = water_col * (1.0 - foam[..., None]) + np.array([0.94, 0.97, 0.99]) * foam[..., None]

    # Gentle distant horizon haze (keeps mid-ocean deep navy vivid)
    fog = np.clip(1.0 - np.exp(-np.maximum(t_water - 22.0, 0.0) * 0.008), 0.0, 0.65)
    water_col = water_col * (1.0 - fog[..., None]) + sky_horizon * fog[..., None]

    col = np.where(is_hit[..., None], np.where(is_beach[..., None], beach_col, water_col), sky)

    # ACES tone map + gamma
    c = np.maximum(col, 0.0)
    ldr = np.clip((c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14), 0.0, 1.0)
    srgb = np.power(ldr, 1.0 / 2.2)
    return (srgb * 255.0 + 0.5).astype(np.uint8)


def draw_charts(draw, x0, y0, w, h, f_sub, f_sm):
    # Two stacked charts: top = Beer-Lambert transmittance, bottom = Schlick Fresnel
    gap = 28
    ch = (h - gap) // 2

    def plot_box(bx, by, bw, bh, title, x_label, y_label, x_ticks, y_ticks):
        draw.rectangle([bx, by, bx + bw, by + bh], fill=(20, 26, 38), outline=(58, 70, 94), width=1)
        draw.text((bx + 10, by + 6), title, fill=(224, 234, 248), font=f_sub)
        px0, py0 = bx + 48, by + 30
        px1, py1 = bx + bw - 16, by + bh - 28
        # Gridlines
        for frac, lbl in y_ticks:
            yy = int(py1 - frac * (py1 - py0))
            draw.line([(px0, yy), (px1, yy)], fill=(36, 44, 62), width=1)
            draw.text((bx + 8, yy - 6), lbl, fill=(140, 154, 180), font=f_sm)
        for frac, lbl in x_ticks:
            xx = int(px0 + frac * (px1 - px0))
            draw.line([(xx, py0), (xx, py1)], fill=(36, 44, 62), width=1)
            draw.text((xx - 10, py1 + 5), lbl, fill=(140, 154, 180), font=f_sm)
        draw.rectangle([px0, py0, px1, py1], outline=(82, 98, 128), width=1)
        draw.text((px0 + (px1 - px0) // 2 - 42, by + bh - 14), x_label, fill=(165, 178, 202), font=f_sm)
        return px0, py0, px1, py1

    # Top chart: Beer-Lambert RGB transmittance (depth 0..15 m)
    px0, py0, px1, py1 = plot_box(
        x0, y0, w, ch,
        "Beer-Lambert Transmittance: exp(-d * k)",
        "Water depth d (m)", "T",
        [(0.0, "0m"), (1/3, "5m"), (2/3, "10m"), (1.0, "15m")],
        [(0.0, "0.0"), (0.5, "0.5"), (1.0, "1.0")],
    )
    curves = [
        (0.45, (238, 94, 84), "R (k=0.45)"),
        (0.12, (74, 204, 140), "G (k=0.12)"),
        (0.05, (86, 168, 250), "B (k=0.05)"),
    ]
    ds = np.linspace(0.0, 15.0, 160)
    for k, col, _ in curves:
        pts = []
        for d in ds:
            tx = px0 + (d / 15.0) * (px1 - px0)
            ty = py1 - np.exp(-d * k) * (py1 - py0)
            pts.append((tx, ty))
        draw.line(pts, fill=col, width=2)
    # Legend inside top-right
    lx = px1 - 92
    for i, (_, col, lbl) in enumerate(curves):
        ly = py0 + 8 + i * 16
        draw.line([(lx, ly + 6), (lx + 16, ly + 6)], fill=col, width=3)
        draw.text((lx + 21, ly), lbl, fill=(215, 224, 240), font=f_sm)

    # Bottom chart: Schlick Fresnel vs incidence angle (0..90 deg)
    by2 = y0 + ch + gap
    px0, py0, px1, py1 = plot_box(
        x0, by2, w, ch,
        "Schlick Fresnel Reflectance (water F0 = 0.02)",
        "Incidence angle (deg)", "F",
        [(0.0, "0"), (1/3, "30"), (2/3, "60"), (1.0, "90")],
        [(0.0, "0.0"), (0.5, "0.5"), (1.0, "1.0")],
    )
    angles = np.linspace(0.0, 90.0, 160)
    pts = []
    for deg in angles:
        cos_t = np.cos(np.deg2rad(deg))
        f = 0.02 + 0.98 * ((1.0 - cos_t) ** 5)
        tx = px0 + (deg / 90.0) * (px1 - px0)
        ty = py1 - f * (py1 - py0)
        pts.append((tx, ty))
    draw.line(pts, fill=(116, 214, 248), width=3)
    # Annotate key points (0 deg -> 0.02, 75 deg -> 0.23, 90 deg -> 1.00)
    draw.text((px0 + 8, py1 - 24), "Normal (0 deg): F = 0.02", fill=(180, 210, 232), font=f_sm)
    draw.text((px1 - 156, py0 + 10), "Grazing (90 deg): F = 1.00", fill=(180, 210, 232), font=f_sm)


def main():
    scene_w, scene_h = 620, 390
    chart_w = 460
    margin = 18
    gap = 18
    top_bar = 52
    bot_bar = 36

    W = margin * 2 + scene_w + gap + chart_w
    H = top_bar + scene_h + bot_bar

    scene_arr = render_water_scene(scene_w, scene_h)
    canvas = Image.new("RGB", (W, H), (14, 20, 30))
    draw = ImageDraw.Draw(canvas)

    f_title = load_font(19)
    f_sub = load_font(13)
    f_sm = load_font(11)

    draw.text((margin, 12), "Water Surface: Multi-Wave Normals, Beer-Lambert Absorption, Fresnel & Foam", fill=(236, 242, 250), font=f_title)
    draw.text((margin, 34), "Angled shoreline over sloped sandy seabed (shallow turquoise -> deep navy + sun glitter)", fill=(154, 174, 202), font=f_sm)

    canvas.paste(Image.fromarray(scene_arr, mode="RGB"), (margin, top_bar))
    draw.rectangle([margin - 1, top_bar - 1, margin + scene_w, top_bar + scene_h], outline=(58, 70, 94), width=1)

    draw_charts(draw, margin + scene_w + gap, top_bar, chart_w, scene_h, f_sub, f_sm)

    draw.text((margin, top_bar + scene_h + 10), "CPU reference: 4-wave Gerstner/sine normal sum, Beer-Lambert k=(0.45,0.12,0.05)/m, Schlick F0=0.02, foamDepth=0.65m", fill=(142, 160, 188), font=f_sm)

    out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "water.png")
    canvas.save(out_path, optimize=True)
    print(f"Wrote {out_path} ({os.path.getsize(out_path) // 1024} KB)")


if __name__ == "__main__":
    main()
