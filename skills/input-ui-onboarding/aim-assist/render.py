#!/usr/bin/env python3
"""Render media/aim-assist.png from Swift --dump output."""
import json
import math
import os
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def load_font(size: int, bold: bool = False):
    candidates = [
        "/System/Library/Fonts/Helvetica.ttc",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/SFNS.ttf",
    ]
    for path in candidates:
        if os.path.exists(path):
            try:
                idx = 1 if (bold and path.endswith(".ttc")) else 0
                return ImageFont.truetype(path, size=size, index=idx)
            except Exception:
                try:
                    return ImageFont.truetype(path, size=size)
                except Exception:
                    pass
    return ImageFont.load_default(size=size)


def fetch_dump_data(skill_dir: str) -> dict:
    swift_files = [
        os.path.join(skill_dir, "AimAssist.swift"),
        os.path.join(skill_dir, "main.swift"),
    ]
    with tempfile.TemporaryDirectory() as td:
        exe = os.path.join(td, "aim_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swift_files, "-o", exe],
            check=True,
            capture_output=True,
            text=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout.strip())


def draw_dashed_line(draw, p0, p1, fill, width=1, dash=6, gap=5):
    x0, y0 = p0
    x1, y1 = p1
    dx, dy = x1 - x0, y1 - y0
    dist = math.hypot(dx, dy)
    if dist < 1e-6:
        return
    ux, uy = dx / dist, dy / dist
    pos = 0.0
    while pos < dist:
        end = min(dist, pos + dash)
        draw.line(
            [(x0 + ux * pos, y0 + uy * pos), (x0 + ux * end, y0 + uy * end)],
            fill=fill,
            width=width,
        )
        pos += dash + gap


def wedge_polygon(cx, cy, r_inner, r_outer, half_deg, steps=36):
    # Forward axis points straight up (-y in image space).
    pts = []
    start_rad = math.radians(-half_deg)
    end_rad = math.radians(half_deg)
    for i in range(steps + 1):
        a = start_rad + (end_rad - start_rad) * (i / steps)
        pts.append((cx + math.sin(a) * r_outer, cy - math.cos(a) * r_outer))
    for i in range(steps, -1, -1):
        a = start_rad + (end_rad - start_rad) * (i / steps)
        pts.append((cx + math.sin(a) * r_inner, cy - math.cos(a) * r_inner))
    return pts


def draw_arc_band(draw, cx, cy, radius, half_deg, outline, width=1, dashed=False):
    pts = []
    steps = 48
    for i in range(steps + 1):
        a = math.radians(-half_deg + 2.0 * half_deg * (i / steps))
        pts.append((cx + math.sin(a) * radius, cy - math.cos(a) * radius))
    if dashed:
        for i in range(0, len(pts) - 1, 2):
            draw.line([pts[i], pts[i + 1]], fill=outline, width=width)
    else:
        draw.line(pts, fill=outline, width=width)


def render(data: dict, out_path: str):
    W, H = 1060, 510
    img = Image.new("RGB", (W, H), (250, 251, 253))
    draw = ImageDraw.Draw(img, "RGBA")

    f_title = load_font(20, bold=True)
    f_sub = load_font(14, bold=True)
    f_label = load_font(12, bold=False)
    f_small = load_font(11, bold=False)

    INK = (26, 34, 46)
    MUTED = (96, 108, 124)
    GRID = (224, 230, 238)
    BORDER = (196, 206, 218)

    draw.text(
        (24, 16),
        "Aim Assist: Angular Slowdown, Rotational Pull, Bullet Magnetism, and Range Falloff",
        fill=INK,
        font=f_title,
    )

    p1 = (24, 54, 546, 486)
    p2 = (566, 54, 1036, 486)
    for box in (p1, p2):
        draw.rounded_rectangle(box, radius=10, fill=(255, 255, 255), outline=BORDER, width=1)

    # ==================== LEFT PANEL: Angular Curves ====================
    draw.text((p1[0] + 16, p1[1] + 12), "1. Angular Slowdown & Magnetism Curves", fill=INK, font=f_sub)

    gx0, gy0, gx1, gy1 = p1[0] + 62, p1[1] + 54, p1[2] - 24, p1[3] - 60
    gw, gh = gx1 - gx0, gy1 - gy0
    max_deg = 15.0

    def pt(deg, val):
        return (gx0 + (deg / max_deg) * gw, gy1 - val * gh)

    bullet_deg = data["bulletConeDeg"]
    pull_deg = data["pullConeDeg"]
    slow_deg = data["slowdownConeDeg"]

    # Cone shaded bands
    bx = gx0 + (bullet_deg / max_deg) * gw
    px = gx0 + (pull_deg / max_deg) * gw
    sx = gx0 + (slow_deg / max_deg) * gw
    draw.rectangle((gx0, gy0, bx, gy1), fill=(254, 226, 226, 150))
    draw.rectangle((bx, gy0, px, gy1), fill=(219, 234, 254, 130))
    draw.rectangle((px, gy0, sx, gy1), fill=(220, 252, 231, 130))

    # Vertical grid & ticks
    for deg in (0, 3, 6, 8, 12, 15):
        xx = gx0 + (deg / max_deg) * gw
        draw.line([(xx, gy0), (xx, gy1)], fill=GRID, width=1)
        draw.text((xx - 8, gy1 + 8), f"{deg}d", fill=MUTED, font=f_small)
    for val in np.linspace(0.0, 1.0, 6):
        yy = gy1 - val * gh
        draw.line([(gx0, yy), (gx1, yy)], fill=GRID, width=1)
        draw.text((gx0 - 30, yy - 6), f"{val:.1f}", fill=MUTED, font=f_small)

    # Cone boundary labels above plot
    draw.text((gx0 + 6, gy0 - 16), "Bullet (3d)", fill=(185, 28, 28), font=f_small)
    draw.text((bx + 12, gy0 - 16), "Pull cone (8d)", fill=(29, 78, 216), font=f_small)
    draw.text((px + 10, gy0 - 16), "Slow (12d)", fill=(21, 128, 61), font=f_small)

    draw.rectangle((gx0, gy0, gx1, gy1), outline=(100, 116, 139), width=2)

    curves = data["curves"]
    slow_pts = [pt(r["angleDeg"], r["slowdown"]) for r in curves]
    pull_pts = [pt(r["angleDeg"], r["pull"]) for r in curves]

    # Bullet magnetism step curve
    draw.line([pt(0.0, 1.0), pt(bullet_deg, 1.0), pt(bullet_deg, 0.0), pt(max_deg, 0.0)], fill=(220, 38, 38), width=2)
    draw.line(pull_pts, fill=(37, 99, 235), width=3, joint="curve")
    draw.line(slow_pts, fill=(16, 185, 129), width=3, joint="curve")

    # Key value annotation placed cleanly inside 0..3 deg band without touching the 3 deg step line
    p_slow0 = pt(0.0, data["minSlowdown"])
    draw.ellipse((p_slow0[0] - 4, p_slow0[1] - 4, p_slow0[0] + 4, p_slow0[1] + 4), fill=(16, 185, 129))
    draw.line([(p_slow0[0] + 4, p_slow0[1] + 4), (p_slow0[0] + 10, p_slow0[1] + 18)], fill=(6, 95, 70), width=1)
    draw.text((p_slow0[0] + 8, p_slow0[1] + 20), f"min slowdown\n= {data['minSlowdown']:.2f}x", fill=(6, 95, 70), font=f_small)

    # Legend in middle-right blank area
    lg_x = gx1 - 208
    lg_y = gy1 - 102
    draw.rounded_rectangle((lg_x, lg_y, lg_x + 198, lg_y + 72), radius=6, fill=(255, 255, 255, 240), outline=BORDER, width=1)
    for idx, (col, txt) in enumerate([
        ((16, 185, 129), "Reticle slowdown mult."),
        ((37, 99, 235), "Rotational pull strength"),
        ((220, 38, 38), "Bullet magnetism snap"),
    ]):
        yy = lg_y + 10 + idx * 20
        draw.line([(lg_x + 10, yy + 6), (lg_x + 28, yy + 6)], fill=col, width=3)
        draw.text((lg_x + 34, yy), txt, fill=INK, font=f_small)

    draw.text((gx0 + gw / 2 - 90, gy1 + 32), "Off-axis angle from reticle (deg)", fill=INK, font=f_label)
    y_txt = Image.new("RGBA", (220, 24), (255, 255, 255, 0))
    yd = ImageDraw.Draw(y_txt)
    yd.text((0, 2), "Multiplier / Normalized weight", fill=INK, font=f_label)
    y_rot = y_txt.rotate(90, expand=True)
    img.paste(y_rot, (p1[0] + 10, int(gy0 + gh / 2 - 98)), y_rot)

    # ==================== RIGHT PANEL: Top-Down Cone & Range Diagram ====================
    draw.text((p2[0] + 16, p2[1] + 12), "2. Top-Down Cones & Effective Range Rings", fill=INK, font=f_sub)

    # Use exaggerated angular scale (2.2x) for visual clarity of 3/8/12 deg wedges, noted in caption
    ang_vis_scale = 2.2
    cx = (p2[0] + p2[2]) / 2.0
    cy = p2[3] - 62.0
    max_plot_r = 326.0
    world_max_r = 65.0
    r_scale = max_plot_r / world_max_r

    min_r_px = data["minRange"] * r_scale
    opt_max_px = data["optimalMaxRange"] * r_scale
    max_r_px = data["maxRange"] * r_scale

    # Draw wedges from outer to inner (from minRange to maxRange)
    outer_poly = wedge_polygon(cx, cy, min_r_px, max_r_px, slow_deg * ang_vis_scale)
    pull_poly = wedge_polygon(cx, cy, min_r_px, max_r_px, pull_deg * ang_vis_scale)
    bullet_poly = wedge_polygon(cx, cy, min_r_px, max_r_px, bullet_deg * ang_vis_scale)

    draw.polygon(outer_poly, fill=(187, 247, 208, 120), outline=(22, 163, 74))
    draw.polygon(pull_poly, fill=(191, 219, 254, 145), outline=(37, 99, 235))
    draw.polygon(bullet_poly, fill=(254, 202, 202, 180), outline=(220, 38, 38))

    # Range arcs
    arc_half = slow_deg * ang_vis_scale + 8.0
    draw_arc_band(draw, cx, cy, min_r_px, arc_half, (148, 163, 184), width=1, dashed=True)
    draw_arc_band(draw, cx, cy, opt_max_px, arc_half, (100, 116, 139), width=2, dashed=True)
    draw_arc_band(draw, cx, cy, max_r_px, arc_half, (71, 85, 105), width=2, dashed=False)

    # Center aim ray
    draw_dashed_line(draw, (cx, cy), (cx, cy - max_plot_r), fill=(71, 85, 105), width=1, dash=5, gap=5)

    # Range labels on right edge of arcs
    def arc_right_pt(r_px, deg_offset=arc_half):
        a = math.radians(deg_offset)
        return (cx + math.sin(a) * r_px, cy - math.cos(a) * r_px)

    p_opt = arc_right_pt(opt_max_px, slow_deg * ang_vis_scale + 4)
    p_max = arc_right_pt(max_r_px, slow_deg * ang_vis_scale + 2)
    draw.text((p_opt[0] + 10, p_opt[1] - 12), f"Full assist\n({data['optimalMaxRange']:.0f} m)", fill=MUTED, font=f_small)
    draw.text((p_max[0] + 12, p_max[1] - 26), f"Max range\n({data['maxRange']:.0f} m)", fill=INK, font=f_small)
    draw.text((cx + 16, cy - min_r_px - 10), f"minRange ({data['minRange']:.0f} m)", fill=MUTED, font=f_small)

    # Plot sample targets with all labels cleanly outside cone rays via thin leader lines
    status_colors = {
        "bullet": ((220, 38, 38), (153, 27, 27)),
        "pull": ((37, 99, 235), (30, 64, 175)),
        "slow": ((22, 163, 74), (21, 128, 61)),
        "ignored": ((100, 116, 139), (71, 85, 105)),
    }
    # Explicit label anchor coordinates placed strictly in open whitespace outside all cone rays
    label_anchors = {
        "bullet": (cx + 76, cy - 118, "left"),
        "pull": (p2[0] + 16, cy - 156, "right"),
        "slow": (cx + 66, cy - 78, "left"),
        "ignored": (cx + 30, cy - 306, "left"),
    }
    for tgt in data["targets"]:
        a = math.radians(tgt["angleDeg"] * ang_vis_scale)
        rr = tgt["dist"] * r_scale
        tx = cx + math.sin(a) * rr
        ty = cy - math.cos(a) * rr
        fill_c, txt_c = status_colors[tgt["status"]]

        lx, ly, attach = label_anchors[tgt["status"]]
        tb = draw.textbbox((lx, ly), tgt["label"], font=f_small)
        if attach == "left":
            end_pt = (tb[0] - 4, (tb[1] + tb[3]) * 0.5)
        else:
            end_pt = (tb[2] + 4, (tb[1] + tb[3]) * 0.5)
        draw.line([(tx, ty), end_pt], fill=fill_c, width=1)
        draw.ellipse((tx - 6, ty - 6, tx + 6, ty + 6), fill=fill_c, outline=(255, 255, 255), width=2)
        draw.text((lx, ly), tgt["label"], fill=txt_c, font=f_small)

    # Player origin marker
    draw.ellipse((cx - 7, cy - 7, cx + 7, cy + 7), fill=INK, outline=(255, 255, 255), width=2)
    draw.text((cx - 20, cy + 10), "Player", fill=INK, font=f_label)

    # Cone angle legend placed in open upper-left corner cleanly above maxRange arc
    leg_y = p2[1] + 54
    draw.text((p2[0] + 16, leg_y), "+/-12 deg: Slowdown", fill=(21, 128, 61), font=f_small)
    draw.text((p2[0] + 16, leg_y + 18), "+/-8 deg: Rot. pull", fill=(29, 78, 216), font=f_small)
    draw.text((p2[0] + 16, leg_y + 36), "+/-3 deg: Bullet snap", fill=(185, 28, 28), font=f_small)

    draw.text(
        (p2[0] + 16, p2[3] - 22),
        "Cone angles scaled 2.2x horizontally for readability; ranges to scale.",
        fill=MUTED,
        font=f_small,
    )

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    img.save(out_path, optimize=True)


def main():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = fetch_dump_data(skill_dir)
    out_path = os.path.join(skill_dir, "media", "aim-assist.png")
    render(data, out_path)
    sz_kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({sz_kb:.1f} KB)")


if __name__ == "__main__":
    main()
