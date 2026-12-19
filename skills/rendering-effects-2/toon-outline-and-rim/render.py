#!/usr/bin/env python3
"""CPU ray-cast comparison render for toon-outline-and-rim."""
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
    if e1 < e0:
        return 1.0 - smoothstep(e1, e0, x)
    t = np.clip((x - e0) / max(e1 - e0, 1e-6), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def sdf_sphere(p, c, r):
    return np.linalg.norm(p - c, axis=-1) - r


def sdf_beveled_box(p, c, b, rad, yaw_rad):
    q = p - c
    ca, sa = np.cos(yaw_rad), np.sin(yaw_rad)
    rx = q[..., 0] * ca + q[..., 2] * sa
    ry = q[..., 1]
    rz = -q[..., 0] * sa + q[..., 2] * ca
    qr = np.stack([rx, ry, rz], axis=-1)
    d = np.abs(qr) - b
    outside = np.linalg.norm(np.maximum(d, 0.0), axis=-1)
    inside = np.minimum(np.maximum(d[..., 0], np.maximum(d[..., 1], d[..., 2])), 0.0)
    return outside + inside - rad


def objects_sdf(p):
    """SDF for hero objects ONLY (ground plane is intersected analytically)."""
    d_sphere = sdf_sphere(p, np.array([-0.86, 0.05, 0.08], dtype=np.float32), 0.72)
    d_box = sdf_beveled_box(
        p,
        np.array([0.82, -0.02, -0.10], dtype=np.float32),
        np.array([0.50, 0.54, 0.50], dtype=np.float32),
        0.09,
        0.58,
    )
    d_min = np.minimum(d_sphere, d_box)
    mat = np.where(d_sphere <= d_box, 1, 2)
    return d_min, mat


def estimate_object_normal(p):
    eps = 1.2e-3
    ex = np.array([eps, 0.0, 0.0], dtype=np.float32)
    ey = np.array([0.0, eps, 0.0], dtype=np.float32)
    ez = np.array([0.0, 0.0, eps], dtype=np.float32)
    nx = objects_sdf(p + ex)[0] - objects_sdf(p - ex)[0]
    ny = objects_sdf(p + ey)[0] - objects_sdf(p - ey)[0]
    nz = objects_sdf(p + ez)[0] - objects_sdf(p - ez)[0]
    n = np.stack([nx, ny, nz], axis=-1)
    return n / np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-6)


def raymarch_scene(width, height):
    ys, xs = np.mgrid[0:height, 0:width].astype(np.float32)
    aspect = width / float(height)
    fov_y = np.deg2rad(42.0)
    tan_half = np.tan(fov_y * 0.5)
    u = ((xs + 0.5) / width * 2.0 - 1.0) * aspect * tan_half
    v = (1.0 - (ys + 0.5) / height * 2.0) * tan_half

    cam_pos = np.array([0.0, 1.15, 4.25], dtype=np.float32)
    target = np.array([0.0, -0.04, 0.0], dtype=np.float32)
    fwd = target - cam_pos
    fwd = fwd / np.linalg.norm(fwd)
    right = np.cross(fwd, np.array([0.0, 1.0, 0.0], dtype=np.float32))
    right = right / np.linalg.norm(right)
    up = np.cross(right, fwd)

    rd = (
        fwd[None, None, :]
        + u[..., None] * right[None, None, :]
        + v[..., None] * up[None, None, :]
    )
    rd = rd / np.linalg.norm(rd, axis=-1, keepdims=True)
    ro = np.broadcast_to(cam_pos, rd.shape).copy()

    # 1. Exact analytic ground plane intersection at y = -0.67 (razor-clean horizon, zero march artifacts)
    floor_y = -0.67
    t_floor = np.where(rd[..., 1] < -1e-4, (floor_y - cam_pos[1]) / np.minimum(rd[..., 1], -1e-4), 1e6)
    floor_hit = (t_floor > 0.0) & (t_floor < 26.0)

    # 2. Raymarch hero objects ONLY (sphere + beveled box)
    t_obj = np.zeros((height, width), dtype=np.float32)
    obj_hit = np.zeros((height, width), dtype=bool)
    obj_mat = np.full((height, width), -1, dtype=np.int32)
    for _ in range(96):
        p = ro + rd * t_obj[..., None]
        d, m = objects_sdf(p)
        newly = (~obj_hit) & (d < 1.0e-3)
        obj_hit |= newly
        obj_mat = np.where(newly, m, obj_mat)
        t_obj = np.where(obj_hit | (t_obj > 12.0), t_obj, t_obj + np.maximum(d * 0.92, 1e-3))

    # Combine analytic floor and hero objects
    t_obj_eff = np.where(obj_hit, t_obj, 1e6)
    t_floor_eff = np.where(floor_hit, t_floor, 1e6)
    pick_obj = obj_hit & (t_obj_eff < t_floor_eff)
    pick_floor = floor_hit & (~pick_obj)
    hit = pick_obj | pick_floor

    t_final = np.where(pick_obj, t_obj_eff, np.where(pick_floor, t_floor_eff, 26.0))
    mat = np.where(pick_obj, obj_mat, np.where(pick_floor, 0, -1))
    p_hit = ro + rd * t_final[..., None]

    obj_normals = estimate_object_normal(ro + rd * np.where(obj_hit, t_obj, 1.0)[..., None])
    floor_normal = np.array([0.0, 1.0, 0.0], dtype=np.float32)
    sky_normal = np.array([0.0, 0.0, 1.0], dtype=np.float32)
    normals = np.where(
        pick_obj[..., None],
        obj_normals,
        np.where(pick_floor[..., None], floor_normal, sky_normal),
    )

    # 3. Distance-scaled inverted-hull silhouette check (objects only)
    t_h = np.zeros((height, width), dtype=np.float32)
    hull_hit = np.zeros((height, width), dtype=bool)
    target_px = 2.8
    for _ in range(80):
        p = ro + rd * t_h[..., None]
        w_expand = (2.0 * np.maximum(t_h, 0.5) * tan_half / float(height)) * target_px
        w_expand = np.clip(w_expand, 0.008, 0.08)
        d_obj, _ = objects_sdf(p)
        d_h = d_obj - w_expand
        newly = (~hull_hit) & (d_h < 1.0e-3)
        hull_hit |= newly
        t_h = np.where(hull_hit | (t_h > 12.0), t_h, t_h + np.maximum(d_h * 0.85, 1e-3))

    hull_outline = hull_hit & (~pick_obj) & (t_h < t_final + 0.08)

    # 4. Crisp shadow ray from surface toward key light
    light_dir = np.array([0.48, 0.74, 0.47], dtype=np.float32)
    light_dir /= np.linalg.norm(light_dir)
    t_sh = np.full((height, width), 0.025, dtype=np.float32)
    in_shadow = np.zeros((height, width), dtype=bool)
    for _ in range(44):
        ps = p_hit + light_dir[None, None, :] * t_sh[..., None]
        ds, _ = objects_sdf(ps)
        in_shadow |= (ds < 1.5e-3) & hit
        t_sh += np.maximum(ds * 0.9, 0.02)

    return {
        "hit": hit,
        "pick_obj": pick_obj,
        "mat": mat,
        "p": p_hit,
        "n": normals,
        "depth": t_final,
        "rd": rd,
        "light_dir": light_dir,
        "in_shadow": in_shadow,
        "hull_outline": hull_outline,
    }


def compute_sobel(depth, normals, rd, hit):
    """3x3 Depth + Normal Sobel with view-angle-compensated depth threshold so slanted faces do not flood."""
    d = np.pad(depth, 1, mode="edge")
    n = np.pad(normals, ((1, 1), (1, 1), (0, 0)), mode="edge")
    kx = np.array([[-1, 0, 1], [-2, 0, 2], [-1, 0, 1]], dtype=np.float32)
    ky = np.array([[-1, -2, -1], [0, 0, 0], [1, 2, 1]], dtype=np.float32)

    h, w = depth.shape
    gxd = np.zeros((h, w), dtype=np.float32)
    gyd = np.zeros((h, w), dtype=np.float32)
    gxn = np.zeros((h, w, 3), dtype=np.float32)
    gyn = np.zeros((h, w, 3), dtype=np.float32)

    for dy in range(3):
        for dx in range(3):
            sl_d = d[dy : dy + h, dx : dx + w]
            sl_n = n[dy : dy + h, dx : dx + w, :]
            gxd += sl_d * kx[dy, dx]
            gyd += sl_d * ky[dy, dx]
            gxn += sl_n * kx[dy, dx]
            gyn += sl_n * ky[dy, dx]

    # View-angle-compensated depth threshold: grazing surfaces naturally have steeper dZ/dPixel.
    ndotv = np.clip(np.abs(np.sum(normals * (-rd), axis=-1)), 0.0, 1.0)
    grazing_scale = 1.0 + 4.8 * np.power(1.0 - ndotv, 1.5)
    depth_edge = (np.sqrt(gxd * gxd + gyd * gyd) / np.maximum(depth, 1e-4)) / grazing_scale

    # Suppress distant horizon fade seam so only real objects and creases ink
    near_mask = smoothstep(16.0, 10.0, depth)
    normal_edge = np.sqrt(np.sum(gxn * gxn + gyn * gyn, axis=-1))

    d_mask = smoothstep(0.18, 0.34, depth_edge) * near_mask
    n_mask = smoothstep(0.85, 1.45, normal_edge) * near_mask
    return np.clip(np.maximum(d_mask, n_mask), 0.0, 1.0)


def shade_panels(data):
    hit = data["hit"]
    pick_obj = data["pick_obj"]
    mat = data["mat"]
    p = data["p"]
    n = data["n"]
    depth = data["depth"]
    rd = data["rd"]
    light_dir = data["light_dir"]
    in_shadow = data["in_shadow"]

    h, w = hit.shape
    grad = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None, None]
    bg = (1.0 - grad) * np.array([0.11, 0.14, 0.21]) + grad * np.array([0.18, 0.22, 0.31])

    # Ground plane fades smoothly into background toward the horizon
    checker = (((np.floor(p[..., 0] * 1.5) + np.floor(p[..., 2] * 1.5)) % 2) == 0).astype(np.float32)
    floor_col = (
        checker[..., None] * np.array([0.33, 0.37, 0.45])
        + (1.0 - checker[..., None]) * np.array([0.26, 0.29, 0.37])
    )
    sphere_col = np.array([0.82, 0.34, 0.24])
    box_col = np.array([0.20, 0.62, 0.60])

    albedo = np.where(
        (mat == 1)[..., None],
        sphere_col,
        np.where((mat == 2)[..., None], box_col, floor_col),
    )

    ndotl = np.sum(n * light_dir[None, None, :], axis=-1)
    v = -rd
    ndotv = np.clip(np.sum(n * v, axis=-1), 0.0, 1.0)
    floor_fog = np.where(mat == 0, smoothstep(8.0, 24.0, depth), 0.0)

    # Panel 1: Standard Lambert diffuse
    lambert_diff = np.clip(ndotl, 0.0, 1.0) * np.where(in_shadow, 0.28, 1.0)
    lambert_rgb = albedo * (0.18 + 0.82 * lambert_diff[..., None])
    lambert_rgb = lambert_rgb * (1.0 - floor_fog[..., None]) + bg * floor_fog[..., None]
    panel1 = np.where(hit[..., None], lambert_rgb, bg)

    # Shared Toon 3-band + Rim base (balanced gain so all 3 cel bands stay distinct on box faces)
    ndotl_eff = np.where(in_shadow, np.minimum(ndotl, 0.12), ndotl)
    clamped = np.clip(ndotl_eff, 0.0, 1.0)
    band = (smoothstep(0.28, 0.34, clamped) + smoothstep(0.62, 0.68, clamped)) * 0.5
    shadow_tint = np.array([0.20, 0.25, 0.42]) * albedo
    toon_diff = shadow_tint + (albedo - shadow_tint) * band[..., None]

    # Light-gated Fresnel rim on hero objects (sphere + beveled box)
    fresnel = np.power(1.0 - ndotv, 3.4)
    rim_band = smoothstep(0.46, 0.62, fresnel)
    rim_gate = 0.20 + 0.80 * smoothstep(-0.10, 0.35, ndotl)
    rim = np.where(pick_obj, rim_band * rim_gate, 0.0)
    toon_rgb = toon_diff + np.array([0.88, 0.94, 1.0]) * (rim[..., None] * 0.45)
    toon_rgb = toon_rgb * (1.0 - floor_fog[..., None]) + bg * floor_fog[..., None]
    toon_base = np.where(hit[..., None], toon_rgb, bg)

    ink = np.array([0.04, 0.05, 0.08])

    # Panel 2: Toon + Rim + Inverted Hull outline
    panel2 = np.where(data["hull_outline"][..., None], ink, toon_base)

    # Panel 3: Toon + Rim + Screen-Space Depth + Normal Sobel outline
    sobel_mask = compute_sobel(depth, n, rd, hit)
    panel3 = toon_base * (1.0 - sobel_mask[..., None]) + ink * sobel_mask[..., None]

    def to_u8(arr):
        srgb = np.power(np.clip(arr, 0.0, 1.0), 1.0 / 2.2)
        return (srgb * 255.0 + 0.5).astype(np.uint8)

    return to_u8(panel1), to_u8(panel2), to_u8(panel3)


def main():
    pw, ph = 360, 290
    data = raymarch_scene(pw, ph)
    p1, p2, p3 = shade_panels(data)

    margin = 18
    gap = 16
    top_bar = 54
    bot_bar = 44
    W = margin * 2 + pw * 3 + gap * 2
    H = top_bar + ph + bot_bar

    canvas = Image.new("RGB", (W, H), (16, 20, 30))
    draw = ImageDraw.Draw(canvas)

    f_title = load_font(19)
    f_sub = load_font(13)
    f_cap = load_font(12)

    draw.text((margin, 12), "Toon Shading, Rim Light & Outlines (CPU Ray-Cast Comparison)", fill=(236, 240, 248), font=f_title)

    panels = [
        (p1, "1. Smooth Lambert Diffuse", "Continuous N.L shading, no rim or outline"),
        (p2, "2. Toon 3-Band + Rim + Inverted Hull", "Distance-scaled 2.8 px hull + Fresnel rim"),
        (p3, "3. Screen-Space Depth+Normal Sobel", "View-angle-compensated depth + normal creases"),
    ]

    for idx, (arr, title, sub) in enumerate(panels):
        x0 = margin + idx * (pw + gap)
        y0 = top_bar
        img_p = Image.fromarray(arr, mode="RGB")
        canvas.paste(img_p, (x0, y0))
        draw.rectangle([x0 - 1, y0 - 1, x0 + pw, y0 + ph], outline=(58, 68, 90), width=1)
        draw.text((x0 + 2, y0 - 20), title, fill=(215, 226, 246), font=f_sub)
        draw.text((x0 + 2, y0 + ph + 8), sub, fill=(148, 162, 190), font=f_cap)

    out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "toon-outline.png")
    canvas.save(out_path, optimize=True)
    print(f"Wrote {out_path} ({os.path.getsize(out_path) // 1024} KB)")


if __name__ == "__main__":
    main()
