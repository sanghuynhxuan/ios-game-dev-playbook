#!/usr/bin/env python3
"""CPU render for decals-and-projected-blobs: OBB decal wall-streaking vs angle-fade + blob shadow heights."""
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


def sample_target_decal(uv):
    """Crisp concentric target + crosshair decal texture in UV [0, 1]^2."""
    d = uv - 0.5
    r = np.sqrt(d[..., 0] ** 2 + d[..., 1] ** 2)
    outer_ring = smoothstep(0.46, 0.44, r) * smoothstep(0.35, 0.37, r)
    mid_ring = smoothstep(0.27, 0.25, r) * smoothstep(0.17, 0.19, r)
    bullseye = smoothstep(0.095, 0.075, r)
    cross = (
        ((np.abs(d[..., 0]) < 0.020) | (np.abs(d[..., 1]) < 0.020))
        & (r < 0.46)
        & (r > 0.11)
    ).astype(np.float32)

    alpha = np.clip(np.maximum(np.maximum(outer_ring, mid_ring), np.maximum(bullseye, cross * 0.90)), 0.0, 1.0)
    col_red = np.array([0.94, 0.24, 0.20], dtype=np.float32)
    col_amber = np.array([0.98, 0.78, 0.22], dtype=np.float32)
    col_white = np.array([0.96, 0.95, 0.92], dtype=np.float32)
    col = np.where((mid_ring > 0.3)[..., None], col_amber, col_red)
    col = np.where((cross > 0.3)[..., None] & (outer_ring < 0.3)[..., None] & (mid_ring < 0.3)[..., None], col_white, col)
    return col, alpha


def render_decal_corner(w, h, enable_angle_fade):
    """Ray-cast L-shaped floor (y=0) + vertical back wall (z=0.35) with OBB decal overlapping the corner."""
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    aspect = w / float(h)
    tan_half = np.tan(np.deg2rad(42.0) * 0.5)
    u = ((xs + 0.5) / w * 2.0 - 1.0) * aspect * tan_half
    v = (1.0 - (ys + 0.5) / h * 2.0) * tan_half

    cam = np.array([-1.55, 1.65, -2.25], dtype=np.float32)
    target = np.array([0.05, 0.38, 0.10], dtype=np.float32)
    fwd = target - cam
    fwd /= np.linalg.norm(fwd)
    right = np.cross(np.array([0.0, 1.0, 0.0], dtype=np.float32), fwd)
    right /= np.linalg.norm(right)
    up = np.cross(fwd, right)

    rd = fwd[None, None, :] + u[..., None] * right[None, None, :] + v[..., None] * up[None, None, :]
    rd /= np.linalg.norm(rd, axis=-1, keepdims=True)

    # Plane 1: Floor y = 0 (for z <= 0.42)
    t_floor = np.where(rd[..., 1] < -1e-4, -cam[1] / np.minimum(rd[..., 1], -1e-4), 1e6)
    pf = cam[None, None, :] + rd * t_floor[..., None]
    valid_floor = (t_floor > 0.0) & (pf[..., 2] <= 0.42) & (pf[..., 0] >= -2.2) & (pf[..., 0] <= 2.2) & (pf[..., 2] >= -2.4)

    # Plane 2: Vertical wall z = 0.42 (for y >= 0)
    t_wall = np.where(rd[..., 2] > 1e-4, (0.42 - cam[2]) / np.maximum(rd[..., 2], 1e-4), 1e6)
    pw = cam[None, None, :] + rd * t_wall[..., None]
    valid_wall = (t_wall > 0.0) & (pw[..., 1] >= 0.0) & (pw[..., 1] <= 1.85) & (pw[..., 0] >= -2.2) & (pw[..., 0] <= 2.2)

    tf = np.where(valid_floor, t_floor, 1e6)
    tw = np.where(valid_wall, t_wall, 1e6)
    hit_floor = tf < tw
    hit_any = np.minimum(tf, tw) < 1e5

    pos = np.where(hit_floor[..., None], pf, pw)
    norm = np.where(
        hit_floor[..., None],
        np.array([0.0, 1.0, 0.0], dtype=np.float32),
        np.array([0.0, 0.0, -1.0], dtype=np.float32),
    )

    # Subtle architectural tile shading
    grid_f = (((np.floor(pos[..., 0] * 2.0) + np.floor(pos[..., 2] * 2.0)) % 2) == 0).astype(np.float32)
    floor_base = grid_f[..., None] * np.array([0.36, 0.40, 0.47]) + (1.0 - grid_f[..., None]) * np.array([0.30, 0.34, 0.41])
    brick_y = np.floor(pos[..., 1] * 4.0)
    brick_x = np.floor(pos[..., 0] * 2.0 + (brick_y % 2) * 0.5)
    brick_t = ((brick_x + brick_y) % 2 == 0).astype(np.float32)
    wall_base = brick_t[..., None] * np.array([0.46, 0.49, 0.55]) + (1.0 - brick_t[..., None]) * np.array([0.40, 0.43, 0.49])
    # Corner ambient occlusion crease where floor meets wall
    corner_dist = np.where(hit_floor, np.abs(0.42 - pos[..., 2]), pos[..., 1])
    ao = 0.72 + 0.28 * smoothstep(0.0, 0.28, corner_dist)

    light = np.array([-0.45, 0.78, -0.44], dtype=np.float32)
    light /= np.linalg.norm(light)
    ndotl = np.clip(np.sum(norm * light[None, None, :], axis=-1), 0.0, 1.0)
    base_col = np.where(hit_floor[..., None], floor_base, wall_base) * (0.28 + 0.75 * ndotl[..., None]) * ao[..., None]

    # OBB Decal overlapping the floor-wall corner: center=(0.0, 0.30, 0.18), size=(1.55, 1.35, 1.55)
    d_center = np.array([0.0, 0.30, 0.18], dtype=np.float32)
    d_size = np.array([1.55, 1.35, 1.55], dtype=np.float32)
    local = (pos - d_center[None, None, :]) / d_size[None, None, :]
    inside = hit_any & (np.abs(local[..., 0]) <= 0.5) & (np.abs(local[..., 1]) <= 0.5) & (np.abs(local[..., 2]) <= 0.5)

    uv = np.stack([local[..., 0] + 0.5, local[..., 2] + 0.5], axis=-1)
    decal_rgb, decal_a = sample_target_decal(uv)

    if enable_angle_fade:
        align = np.sum(norm * np.array([0.0, 1.0, 0.0])[None, None, :], axis=-1)
        angle_a = smoothstep(np.cos(np.deg2rad(70.0)), np.cos(np.deg2rad(30.0)), align)
    else:
        angle_a = np.ones((h, w), dtype=np.float32)

    final_a = np.where(inside, decal_a * angle_a * 0.92, 0.0)
    shaded = base_col * (1.0 - final_a[..., None]) + decal_rgb * final_a[..., None]

    bg = np.array([0.08, 0.10, 0.15], dtype=np.float32)
    col = np.where(hit_any[..., None], shaded, bg)
    srgb = np.power(np.clip(col, 0.0, 1.0), 1.0 / 2.2)
    return (srgb * 255.0 + 0.5).astype(np.uint8)


def render_blob_heights(w, h):
    """3 floating spheres over a gridded floor at h = 0.0, 0.8, 1.8 m with analytic blob shadows."""
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    aspect = w / float(h)
    tan_half = np.tan(np.deg2rad(40.0) * 0.5)
    u = ((xs + 0.5) / w * 2.0 - 1.0) * aspect * tan_half
    v = (1.0 - (ys + 0.5) / h * 2.0) * tan_half

    cam = np.array([0.0, 2.35, -5.85], dtype=np.float32)
    target = np.array([0.0, 0.95, 0.0], dtype=np.float32)
    fwd = target - cam
    fwd /= np.linalg.norm(fwd)
    right = np.cross(np.array([0.0, 1.0, 0.0], dtype=np.float32), fwd)
    right /= np.linalg.norm(right)
    up = np.cross(fwd, right)

    rd = fwd[None, None, :] + u[..., None] * right[None, None, :] + v[..., None] * up[None, None, :]
    rd /= np.linalg.norm(rd, axis=-1, keepdims=True)

    sphere_r = 0.42
    casters = [
        (-1.75, 0.0, np.array([0.30, 0.72, 0.88], dtype=np.float32)),
        ( 0.00, 0.8, np.array([0.36, 0.80, 0.58], dtype=np.float32)),
        ( 1.75, 1.8, np.array([0.92, 0.66, 0.30], dtype=np.float32)),
    ]

    # Floor intersection y = 0
    t_floor = np.where(rd[..., 1] < -1e-4, -cam[1] / np.minimum(rd[..., 1], -1e-4), 1e6)
    pf = cam[None, None, :] + rd * t_floor[..., None]
    hit_floor = (t_floor > 0.0) & (t_floor < 28.0)

    # Evaluate floor checkerboard + analytic blob shadows from all 3 spheres
    gx = np.floor(pf[..., 0] * 1.4)
    gz = np.floor(pf[..., 2] * 1.4)
    chk = (((gx + gz) % 2) == 0).astype(np.float32)
    floor_col = chk[..., None] * np.array([0.42, 0.46, 0.54]) + (1.0 - chk[..., None]) * np.array([0.34, 0.38, 0.46])
    dist_fog = smoothstep(7.0, 22.0, t_floor)
    bg = np.array([0.09, 0.11, 0.17], dtype=np.float32)
    floor_col = floor_col * (1.0 - dist_fog[..., None]) + bg * dist_fog[..., None]

    base_r = 0.48
    spread = 0.28
    base_op = 0.74
    max_h = 2.5
    shadow_acc = np.zeros((h, w), dtype=np.float32)
    for cx, ch, _ in casters:
        rad = base_r + spread * ch
        hf = np.power(max(0.0, 1.0 - ch / max_h), 1.35)
        dist = np.sqrt((pf[..., 0] - cx) ** 2 + (pf[..., 2] - 0.0) ** 2)
        uu = dist / rad
        gauss = np.exp(-3.2 * uu * uu)
        win = 1.0 - smoothstep(0.68, 1.0, uu)
        op = np.where(uu < 1.0, base_op * hf * gauss * win, 0.0)
        shadow_acc = np.maximum(shadow_acc, op)

    floor_shaded = floor_col * (1.0 - shadow_acc[..., None])

    # Intersect spheres
    best_t = np.where(hit_floor, t_floor, 1e6)
    final_col = np.where(hit_floor[..., None], floor_shaded, bg)

    light = np.array([0.40, 0.82, -0.41], dtype=np.float32)
    light /= np.linalg.norm(light)
    view_v = -rd

    for cx, ch, scol in casters:
        sc = np.array([cx, ch + sphere_r, 0.0], dtype=np.float32)
        oc = cam - sc
        b = np.sum(oc[None, None, :] * rd, axis=-1)
        c_val = float(np.dot(oc, oc)) - sphere_r * sphere_r
        disc = b * b - c_val
        t_s = np.where(disc >= 0.0, -b - np.sqrt(np.maximum(disc, 0.0)), 1e6)
        closer = (t_s > 0.0) & (t_s < best_t)
        ps = cam[None, None, :] + rd * t_s[..., None]
        ns = (ps - sc[None, None, :]) / sphere_r
        ndotl = np.clip(np.sum(ns * light[None, None, :], axis=-1), 0.0, 1.0)
        hv = view_v + light[None, None, :]
        hv /= np.linalg.norm(hv, axis=-1, keepdims=True)
        spec = np.power(np.clip(np.sum(ns * hv, axis=-1), 0.0, 1.0), 42.0) * 0.45
        rim = np.power(1.0 - np.clip(np.sum(ns * view_v, axis=-1), 0.0, 1.0), 3.0) * 0.25
        s_rgb = scol * (0.20 + 0.82 * ndotl[..., None]) + spec[..., None] + rim[..., None] * np.array([0.75, 0.85, 1.0])
        final_col = np.where(closer[..., None], s_rgb, final_col)
        best_t = np.where(closer, t_s, best_t)

    srgb = np.power(np.clip(final_col, 0.0, 1.0), 1.0 / 2.2)
    return (srgb * 255.0 + 0.5).astype(np.uint8)


def main():
    sub_w, sub_h = 270, 310
    blob_w, blob_h = 540, 310
    margin = 18
    gap_in = 12
    gap_mid = 22
    top_bar = 54
    bot_bar = 44

    W = margin * 2 + sub_w * 2 + gap_in + gap_mid + blob_w
    H = top_bar + sub_h + bot_bar

    raw_img = render_decal_corner(sub_w, sub_h, enable_angle_fade=False)
    fade_img = render_decal_corner(sub_w, sub_h, enable_angle_fade=True)
    blob_img = render_blob_heights(blob_w, blob_h)

    canvas = Image.new("RGB", (W, H), (15, 18, 26))
    draw = ImageDraw.Draw(canvas)

    f_title = load_font(19)
    f_sub = load_font(13)
    f_cap = load_font(12)

    draw.text((margin, 12), "OBB Projected Decals (Angle Fade vs Streaking) & Analytic Blob Shadows", fill=(236, 240, 248), font=f_title)

    x1 = margin
    x2 = margin + sub_w + gap_in
    x3 = x2 + sub_w + gap_mid
    y0 = top_bar

    canvas.paste(Image.fromarray(raw_img, mode="RGB"), (x1, y0))
    canvas.paste(Image.fromarray(fade_img, mode="RGB"), (x2, y0))
    canvas.paste(Image.fromarray(blob_img, mode="RGB"), (x3, y0))

    for bx, bw in ((x1, sub_w), (x2, sub_w), (x3, blob_w)):
        draw.rectangle([bx - 1, y0 - 1, bx + bw, y0 + sub_h], outline=(58, 68, 92), width=1)

    draw.text((x1 + 2, y0 - 20), "1A. Raw OBB Decal (No Angle Fade)", fill=(248, 162, 150), font=f_sub)
    draw.text((x1 + 2, y0 + sub_h + 8), "Streaks vertically up perpendicular wall", fill=(160, 168, 190), font=f_cap)

    draw.text((x2 + 2, y0 - 20), "1B. Normal-Angle Faded (30-70 deg)", fill=(138, 224, 186), font=f_sub)
    draw.text((x2 + 2, y0 + sub_h + 8), "Clean floor cut, zero wall streaking", fill=(160, 168, 190), font=f_cap)

    draw.text((x3 + 2, y0 - 20), "2. Grounded Blob Shadow vs Height (h = 0.0, 0.8, 1.8 m)", fill=(164, 212, 248), font=f_sub)
    draw.text((x3 + 2, y0 + sub_h + 8), "h=0.0m: r=0.48m op=0.74   |   h=0.8m: r=0.70m op=0.44   |   h=1.8m: r=0.98m op=0.13", fill=(160, 168, 190), font=f_cap)

    # Small height badges directly inside blob panel above/near each sphere column
    draw.text((x3 + 66, y0 + 14), "h = 0.0 m", fill=(140, 216, 244), font=f_cap)
    draw.text((x3 + 240, y0 + 14), "h = 0.8 m", fill=(144, 232, 184), font=f_cap)
    draw.text((x3 + 412, y0 + 14), "h = 1.8 m", fill=(248, 198, 120), font=f_cap)

    out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "decals.png")
    canvas.save(out_path, optimize=True)
    print(f"Wrote {out_path} ({os.path.getsize(out_path) // 1024} KB)")


if __name__ == "__main__":
    main()
