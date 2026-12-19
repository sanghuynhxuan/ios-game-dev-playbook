#!/usr/bin/env python3
"""Generates media/picking.png from RaycastPicking.swift + main.swift --dump."""
import json
import os
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def load_font(size, mono=False):
    candidates = (
        ["/System/Library/Fonts/Menlo.ttc", "/System/Library/Fonts/SFNSMono.ttf"]
        if mono
        else ["/System/Library/Fonts/Helvetica.ttc", "/System/Library/Fonts/Supplemental/Arial.ttf"]
    )
    for path in candidates:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size)
            except OSError:
                pass
    return ImageFont.load_default()


def run_swift_dump(skill_dir):
    swifts = sorted(
        os.path.join(skill_dir, fn)
        for fn in os.listdir(skill_dir)
        if fn.endswith(".swift")
    )
    with tempfile.TemporaryDirectory() as td:
        exe = os.path.join(td, "raycast_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swifts, "-o", exe],
            check=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout)


def draw_dashed_line(draw, p0, p1, fill, width=1, dash=6, gap=4):
    x0, y0 = p0
    x1, y1 = p1
    dx = x1 - x0
    dy = y1 - y0
    dist = (dx * dx + dy * dy) ** 0.5
    if dist < 1e-3:
        return
    ux, uy = dx / dist, dy / dist
    pos = 0.0
    while pos < dist:
        end = min(pos + dash, dist)
        draw.line(
            [(x0 + ux * pos, y0 + uy * pos), (x0 + ux * end, y0 + uy * end)],
            fill=fill,
            width=width,
        )
        pos += dash + gap


def render():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = run_swift_dump(skill_dir)

    W, H = 1200, 560
    BG = (15, 20, 30)
    PANEL_BG = (22, 29, 43)
    BORDER = (52, 65, 90)
    TEXT = (232, 238, 248)
    MUTED = (148, 163, 184)

    img = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(img)

    f_title = load_font(22)
    f_sub = load_font(14)
    f_label = load_font(13)
    f_mono = load_font(12, mono=True)

    # Header
    draw.text((28, 16), "3D Raycast & Screen-Space Picking (Metal NDC z in [0, 1])", fill=TEXT, font=f_title)
    draw.text(
        (28, 44),
        "Left: CPU-raycasted pick ID + normal shading with picked pixel crosshair   |   Right: Top-down XZ frustum and hit depths",
        fill=MUTED,
        font=f_sub,
    )

    # Panel rects
    left_box = (28, 76, 588, 532)
    right_box = (612, 76, 1172, 532)
    for box in (left_box, right_box):
        draw.rounded_rectangle(box, radius=10, fill=PANEL_BG, outline=BORDER, width=1)

    # --- LEFT PANEL: Raycasted 3D Scene ---
    draw.text((left_box[0] + 16, left_box[1] + 12), "CPU-Raycasted Scene (320x240 -> scaled)", fill=TEXT, font=f_sub)
    sw, sh = data["width"], data["height"]
    rgb_arr = np.array(data["rgb"], dtype=np.uint8).reshape((sh, sw, 3))
    scene_img = Image.fromarray(rgb_arr, mode="RGB")

    # Fit into (520 x 390) inside left panel
    target_w, target_h = 520, 390
    scene_scaled = scene_img.resize((target_w, target_h), Image.Resampling.BILINEAR)
    sx0 = left_box[0] + 20
    sy0 = left_box[1] + 42
    img.paste(scene_scaled, (sx0, sy0))
    draw.rectangle((sx0, sy0, sx0 + target_w, sy0 + target_h), outline=BORDER, width=1)

    # Draw picked crosshair
    pick = data["pick"]
    cpx = sx0 + (pick["px"] / sw) * target_w
    cpy = sy0 + (pick["py"] / sh) * target_h
    cross_col = (255, 240, 90)
    r_outer = 14
    draw.ellipse((cpx - r_outer, cpy - r_outer, cpx + r_outer, cpy + r_outer), outline=cross_col, width=2)
    draw.line((cpx - 22, cpy, cpx - 6, cpy), fill=cross_col, width=2)
    draw.line((cpx + 6, cpy, cpx + 22, cpy), fill=cross_col, width=2)
    draw.line((cpx, cpy - 22, cpx, cpy - 6), fill=cross_col, width=2)
    draw.line((cpx, cpy + 6, cpx, cpy + 22), fill=cross_col, width=2)

    # Callout badge for picked hit
    badge_x0 = sx0 + 12
    badge_y0 = sy0 + 12
    badge_x1 = sx0 + 368
    badge_y1 = sy0 + 78
    draw.rounded_rectangle((badge_x0, badge_y0, badge_x1, badge_y1), radius=6, fill=(14, 19, 30), outline=cross_col, width=1)
    draw.text((badge_x0 + 10, badge_y0 + 8), f"Picked px ({int(pick['px'])}, {int(pick['py'])}) -> ID {pick['objectID']} ({pick['kind']})", fill=cross_col, font=f_mono)
    draw.text((badge_x0 + 10, badge_y0 + 28), f"Hit dist t = {pick['distance']:.2f} m  world=({pick['hx']:.2f}, {pick['hy']:.2f}, {pick['hz']:.2f})", fill=TEXT, font=f_mono)
    draw.text((badge_x0 + 10, badge_y0 + 48), f"Barycentric (u, v) = ({pick['u']:.2f}, {pick['v']:.2f})", fill=(170, 220, 255), font=f_mono)
    draw.line((badge_x1 - 24, badge_y1, cpx - r_outer * 0.7, cpy - r_outer * 0.7), fill=cross_col, width=1)

    # Legend below scene
    leg_y = sy0 + target_h + 7
    legend_items = [
        (0, (56, 198, 232), "ID 2: Sphere"),
        (124, (244, 168, 62), "ID 3: AABB"),
        (240, (236, 94, 148), "ID 4: Triangle Mesh"),
        (414, (72, 86, 112), "ID 1: Plane"),
    ]
    for dx, col, txt in legend_items:
        lx = sx0 + dx
        draw.rectangle((lx, leg_y + 2, lx + 12, leg_y + 14), fill=col)
        draw.text((lx + 18, leg_y + 1), txt, fill=MUTED, font=f_label)

    # --- RIGHT PANEL: Top-Down XZ Frustum & Hit Depths ---
    draw.text((right_box[0] + 16, right_box[1] + 12), "Top-Down Frustum & Ray Hit Depths (XZ Plane)", fill=TEXT, font=f_sub)
    px0, py0, px1, py1 = right_box[0] + 50, right_box[1] + 44, right_box[2] - 24, right_box[3] - 46
    draw.rectangle((px0, py0, px1, py1), fill=(15, 20, 31), outline=BORDER, width=1)

    # World XZ bounds: x in [-4.5, 4.5], z in [-3.5, 7.2] (camera at z=6.2 looking toward -Z)
    x_min, x_max = -4.5, 4.5
    z_min, z_max = -3.2, 7.2

    def to_px(wx, wz):
        u = (wx - x_min) / (x_max - x_min)
        v = (wz - z_min) / (z_max - z_min)
        return px0 + u * (px1 - px0), py0 + v * (py1 - py0)

    # Grid lines
    for gx in range(-4, 5):
        x_sc, _ = to_px(gx, 0)
        draw.line((x_sc, py0, x_sc, py1), fill=(30, 39, 58), width=1)
        draw.text((x_sc - 8, py1 + 6), f"{gx}", fill=MUTED, font=f_mono)
    for gz in range(-2, 8, 2):
        _, y_sc = to_px(0, gz)
        draw.line((px0, y_sc, px1, y_sc), fill=(30, 39, 58), width=1)
        draw.text((px0 - 30, y_sc - 6), f"{gz:+d}", fill=MUTED, font=f_mono)

    draw.text(((px0 + px1) // 2 - 40, py1 + 24), "World X (m)", fill=MUTED, font=f_label)
    draw.text((right_box[0] + 8, py0 + 4), "Z (m)", fill=MUTED, font=f_label)

    # Frustum wedge
    cam_pos = data["cameraPos"]
    cx, cz = cam_pos[0], cam_pos[2]
    cam_pt = to_px(cx, cz)
    fr = data["frustumXZ"]
    nearL = to_px(fr["nearL"][0], fr["nearL"][1])
    nearR = to_px(fr["nearR"][0], fr["nearR"][1])

    # Compute frustum side rays clipped to plot box
    def ray_to_z(p_from, p_thru, z_target):
        dx = p_thru[0] - p_from[0]
        dz = p_thru[1] - p_from[1]
        t = (z_target - p_from[1]) / (dz if abs(dz) > 1e-5 else -1.0)
        return (p_from[0] + dx * t, z_target)

    edge_l_w = ray_to_z((cx, cz), fr["nearL"], z_min)
    edge_r_w = ray_to_z((cx, cz), fr["nearR"], z_min)
    edge_l = to_px(max(x_min, min(x_max, edge_l_w[0])), edge_l_w[1])
    edge_r = to_px(max(x_min, min(x_max, edge_r_w[0])), edge_r_w[1])
    draw_dashed_line(draw, cam_pt, edge_l, fill=(90, 125, 175), width=2)
    draw_dashed_line(draw, cam_pt, edge_r, fill=(90, 125, 175), width=2)
    draw.line((nearL, nearR), fill=(120, 200, 255), width=3)

    # Draw object XZ footprints
    # Sphere: center (-1.65, 0.35), r=0.95
    sp_tl = to_px(-1.65 - 0.95, 0.35 - 0.95)
    sp_br = to_px(-1.65 + 0.95, 0.35 + 0.95)
    draw.ellipse((sp_tl[0], sp_tl[1], sp_br[0], sp_br[1]), fill=(25, 78, 98), outline=(56, 198, 232), width=2)
    sp_c = to_px(-1.65, 0.35)
    draw.text((sp_c[0] - 24, sp_c[1] - 7), "Sphere", fill=TEXT, font=f_mono)

    # AABB: x in [-0.45, 0.95], z in [-1.65, -0.25]
    bx_tl = to_px(-0.45, -1.65)
    bx_br = to_px(0.95, -0.25)
    draw.rectangle((bx_tl[0], bx_tl[1], bx_br[0], bx_br[1]), fill=(92, 62, 26), outline=(244, 168, 62), width=2)
    bx_c = to_px(0.25, -0.95)
    draw.text((bx_c[0] - 18, bx_c[1] - 7), "AABB", fill=TEXT, font=f_mono)

    # Pyramid base: x in [1.05, 2.65], z in [-0.25, 1.35], apex (1.85, 0.55)
    py_tl = to_px(1.05, -0.25)
    py_br = to_px(2.65, 1.35)
    py_ap = to_px(1.85, 0.55)
    draw.rectangle((py_tl[0], py_tl[1], py_br[0], py_br[1]), fill=(96, 36, 62), outline=(236, 94, 148), width=2)
    draw.line((py_tl, py_br), fill=(180, 74, 118), width=1)
    draw.line(((py_br[0], py_tl[1]), (py_tl[0], py_br[1])), fill=(180, 74, 118), width=1)
    draw.text((py_ap[0] - 26, py_tl[1] - 16), "Pyramid", fill=(255, 180, 210), font=f_mono)

    # Fan rays
    for r in data["fanRays"]:
        p0 = to_px(r["ox"], r["oz"])
        p1 = to_px(max(x_min, min(x_max, r["ex"])), max(z_min, min(z_max, r["ez"])))
        is_obj_hit = r["hit"]
        ray_col = (100, 220, 175) if is_obj_hit else (68, 82, 108)
        draw.line((p0, p1), fill=ray_col, width=1)
        if is_obj_hit:
            draw.ellipse((p1[0] - 4, p1[1] - 4, p1[0] + 4, p1[1] + 4), fill=(110, 245, 190), outline=(15, 20, 30))

    # Picked ray highlighted in yellow with leader callout in open space right of Pyramid
    pick_o = to_px(pick["ox"], pick["oz"])
    pick_h = to_px(pick["hx"], pick["hz"])
    draw.line((pick_o, pick_h), fill=cross_col, width=3)
    draw.ellipse((pick_h[0] - 6, pick_h[1] - 6, pick_h[0] + 6, pick_h[1] + 6), fill=cross_col, outline=(20, 20, 20), width=1)
    lbl_x = py_br[0] + 16
    lbl_y = py_br[1] + 14
    draw.line((pick_h[0] + 5, pick_h[1] + 5, lbl_x - 4, lbl_y + 5), fill=cross_col, width=1)
    draw.text((lbl_x, lbl_y - 2), f"t={pick['distance']:.2f}m", fill=cross_col, font=f_mono)

    # Camera marker
    draw.polygon(
        [(cam_pt[0], cam_pt[1] - 8), (cam_pt[0] - 8, cam_pt[1] + 7), (cam_pt[0] + 8, cam_pt[1] + 7)],
        fill=(120, 200, 255),
        outline=TEXT,
    )
    draw.text((cam_pt[0] + 14, cam_pt[1] - 8), "Camera (0, 2.3, 6.2)", fill=(160, 215, 255), font=f_mono)

    # Right panel legend (placed bottom-left clearly left of Camera triangle at X=0)
    rl_x0, rl_y0, rl_x1, rl_y1 = px0 + 10, py1 - 72, px0 + 182, py1 - 10
    draw.rounded_rectangle((rl_x0, rl_y0, rl_x1, rl_y1), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.line((rl_x0 + 10, rl_y0 + 14, rl_x0 + 30, rl_y0 + 14), fill=(100, 220, 175), width=2)
    draw.text((rl_x0 + 38, rl_y0 + 7), "Fan ray hits", fill=TEXT, font=f_mono)
    draw.line((rl_x0 + 10, rl_y0 + 31, rl_x0 + 30, rl_y0 + 31), fill=cross_col, width=3)
    draw.text((rl_x0 + 38, rl_y0 + 24), "Picked ray", fill=cross_col, font=f_mono)
    draw.line((rl_x0 + 10, rl_y0 + 48, rl_x0 + 30, rl_y0 + 48), fill=(90, 125, 175), width=2)
    draw.text((rl_x0 + 38, rl_y0 + 41), "Frustum bounds", fill=MUTED, font=f_mono)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "picking.png")
    img.save(out_path, format="PNG", optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    render()
