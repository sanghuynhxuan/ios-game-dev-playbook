#!/usr/bin/env python3
"""Render media/joystick.png from Swift --dump output."""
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
        os.path.join(skill_dir, "VirtualJoystick.swift"),
        os.path.join(skill_dir, "GestureRecogniser.swift"),
        os.path.join(skill_dir, "main.swift"),
    ]
    with tempfile.TemporaryDirectory() as td:
        exe = os.path.join(td, "joystick_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swift_files, "-o", exe],
            check=True,
            capture_output=True,
            text=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout.strip())


def draw_dashed_line(draw, p0, p1, fill, width=2, dash=8, gap=6):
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


def draw_dashed_rect(draw, box, outline, width=2, dash=8, gap=6):
    x0, y0, x1, y1 = box
    draw_dashed_line(draw, (x0, y0), (x1, y0), outline, width, dash, gap)
    draw_dashed_line(draw, (x1, y0), (x1, y1), outline, width, dash, gap)
    draw_dashed_line(draw, (x1, y1), (x0, y1), outline, width, dash, gap)
    draw_dashed_line(draw, (x0, y1), (x0, y0), outline, width, dash, gap)


def render(data: dict, out_path: str):
    W, H = 1040, 540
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

    # Main title
    draw.text(
        (24, 16),
        "Virtual Thumbstick: Floating Zone, Radial Dead Zone, and Power Response Curve",
        fill=INK,
        font=f_title,
    )

    # Panel containers
    p1 = (24, 54, 468, 516)
    p2 = (490, 54, 1016, 516)
    for box in (p1, p2):
        draw.rounded_rectangle(box, radius=10, fill=(255, 255, 255), outline=BORDER, width=1)

    # ==================== LEFT PANEL: Thumbstick Diagram ====================
    draw.text((p1[0] + 16, p1[1] + 12), "1. Floating Zone & Radial Geometry", fill=INK, font=f_sub)

    # Coordinate transform for left panel (world 0..260 -> panel inner box)
    lx0, ly0, lx1, ly1 = p1[0] + 24, p1[1] + 46, p1[2] - 24, p1[3] - 46
    side = min(lx1 - lx0, ly1 - ly0)
    ox_off = lx0 + (lx1 - lx0 - side) / 2.0
    oy_off = ly0 + (ly1 - ly0 - side) / 2.0
    scale = side / 260.0

    def to_px(wx, wy):
        # y-up in diagram space
        return (ox_off + wx * scale, oy_off + (260.0 - wy) * scale)

    zone = data["zone"]
    zx0, zy0 = to_px(zone["x"], zone["y"] + zone["h"])
    zx1, zy1 = to_px(zone["x"] + zone["w"], zone["y"])
    draw.rectangle((zx0, zy0, zx1, zy1), fill=(235, 244, 255, 160))
    draw_dashed_rect(draw, (zx0, zy0, zx1, zy1), outline=(59, 130, 246), width=2, dash=8, gap=5)
    draw.text((zx0 + 8, zy0 + 6), "Floating activation zone", fill=(37, 99, 235), font=f_label)

    origin = data["origin"]
    knob = data["knob"]
    outer_r = data["outerRadius"]
    dz_frac = data["deadZoneFraction"]
    dz_r = outer_r * dz_frac

    cx, cy = to_px(origin["x"], origin["y"])
    outer_px = outer_r * scale
    dz_px = dz_r * scale

    # 8-way sector guides inside outer ring
    for k in range(8):
        ang = k * math.pi / 4.0
        ex = cx + math.cos(ang) * outer_px
        ey = cy - math.sin(ang) * outer_px
        draw.line([(cx, cy), (ex, ey)], fill=(212, 222, 235), width=1)

    # Outer ring
    draw.ellipse(
        (cx - outer_px, cy - outer_px, cx + outer_px, cy + outer_px),
        fill=(241, 245, 249, 150),
        outline=(51, 65, 85),
        width=2,
    )

    # Dead zone ring
    draw.ellipse(
        (cx - dz_px, cy - dz_px, cx + dz_px, cy + dz_px),
        fill=(254, 226, 226, 210),
        outline=(220, 38, 38),
        width=2,
    )

    # Origin marker
    draw.ellipse((cx - 4, cy - 4, cx + 4, cy + 4), fill=(30, 41, 59))

    # Deflection vector and knob
    kx, ky = to_px(knob["x"], knob["y"])
    draw.line([(cx, cy), (kx, ky)], fill=(16, 185, 129), width=3)
    knob_r = 16
    draw.ellipse(
        (kx - knob_r, ky - knob_r, kx + knob_r, ky + knob_r),
        fill=(16, 185, 129, 220),
        outline=(6, 95, 70),
        width=2,
    )
    draw.ellipse((kx - 3, ky - 3, kx + 3, ky + 3), fill=(255, 255, 255))

    # Callout annotations (carefully positioned with leader lines, zero overlap)
    # Dead zone callout (cleanly below outer ring)
    dz_label_y = cy + outer_px + 14
    draw.line([(cx - dz_px * 0.4, cy + dz_px * 0.9), (cx - 12, dz_label_y - 2)], fill=(220, 38, 38), width=1)
    draw.text((cx - 88, dz_label_y), f"Dead zone ({int(dz_frac*100)}% = {dz_r:.1f} pt)", fill=(185, 28, 28), font=f_small)

    # Outer ring callout (top-right, clear of ring)
    draw.text((cx - 58, cy - outer_px - 22), f"Outer clamp R = {outer_r:.0f} pt", fill=(51, 65, 85), font=f_small)

    # Knob callout
    draw.text((kx + 20, ky - 8), "Thumb knob", fill=(6, 95, 70), font=f_small)

    # Origin callout (inside upper-left quadrant, clear of ring)
    draw.line([(cx - 4, cy - 4), (cx - 22, cy - 26)], fill=INK, width=1)
    draw.text((cx - 64, cy - 52), "Touch-down\norigin", fill=INK, font=f_small)

    # Bottom caption for panel 1
    draw.text(
        (p1[0] + 16, p1[3] - 28),
        "Active travel rescales [11.5 pt, 64.0 pt] smoothly to [0.0, 1.0].",
        fill=MUTED,
        font=f_small,
    )

    # ==================== RIGHT PANEL: Response Curves ====================
    draw.text((p2[0] + 16, p2[1] + 12), "2. Raw vs Rescaled Dead-Zone Response Curves", fill=INK, font=f_sub)

    # Dedicated 2-row legend bar cleanly above the plot (zero overlap with data curves)
    lg_x0 = p2[0] + 16
    lg_y0 = p2[1] + 38
    lg_x1 = p2[2] - 16
    lg_y1 = lg_y0 + 46
    draw.rounded_rectangle((lg_x0, lg_y0, lg_x1, lg_y1), radius=6, fill=(248, 250, 252), outline=BORDER, width=1)

    row1 = [
        ((220, 38, 38), "Unscaled dead zone", True),
        ((100, 116, 139), "Rescaled linear (1.0)", False),
        ((59, 130, 246), "Power (exp = 1.5)", False),
    ]
    row2 = [
        ((16, 185, 129), "Power (exp = 1.8, default)", False),
        ((139, 92, 246), "Power (exp = 2.0)", False),
    ]
    for r_idx, row_items in enumerate((row1, row2)):
        yy = lg_y0 + 8 + r_idx * 19
        xx = lg_x0 + 12
        for col, text, is_dashed in row_items:
            if is_dashed:
                draw_dashed_line(draw, (xx, yy + 6), (xx + 18, yy + 6), fill=col, width=2, dash=4, gap=3)
            else:
                draw.line([(xx, yy + 6), (xx + 18, yy + 6)], fill=col, width=3)
            draw.text((xx + 24, yy), text, fill=INK, font=f_small)
            tb = draw.textbbox((0, 0), text, font=f_small)
            xx += 24 + (tb[2] - tb[0]) + 18

    gx0, gy0, gx1, gy1 = p2[0] + 62, lg_y1 + 14, p2[2] - 24, p2[3] - 58
    gw, gh = gx1 - gx0, gy1 - gy0

    def plot_pt(r, y):
        return (gx0 + r * gw, gy1 - y * gh)

    # Dead zone shaded band
    dz_x = gx0 + dz_frac * gw
    draw.rectangle((gx0, gy0, dz_x, gy1), fill=(254, 242, 242))
    draw.line([(dz_x, gy0), (dz_x, gy1)], fill=(239, 68, 68), width=1)
    draw.text((gx0 + 6, gy0 + 8), "Dead\nzone", fill=(185, 28, 28), font=f_small)

    # Grid lines and ticks
    for tick in np.linspace(0.0, 1.0, 6):
        px = gx0 + tick * gw
        py = gy1 - tick * gh
        draw.line([(px, gy0), (px, gy1)], fill=GRID, width=1)
        draw.line([(gx0, py), (gx1, py)], fill=GRID, width=1)
        draw.text((px - 10, gy1 + 8), f"{tick:.1f}", fill=MUTED, font=f_small)
        draw.text((gx0 - 30, py - 6), f"{tick:.1f}", fill=MUTED, font=f_small)

    # Axes border
    draw.rectangle((gx0, gy0, gx1, gy1), outline=(100, 116, 139), width=2)

    curves = data["curves"]

    # Plot unscaled dead zone cleanly in two pieces + vertical jump
    draw.line([plot_pt(0.0, 0.0), plot_pt(dz_frac, 0.0)], fill=(220, 38, 38), width=2)
    draw_dashed_line(draw, plot_pt(dz_frac, dz_frac), plot_pt(1.0, 1.0), fill=(220, 38, 38), width=2, dash=7, gap=5)

    # Highlight the jump discontinuity
    j0 = plot_pt(dz_frac, 0.0)
    j1 = plot_pt(dz_frac, dz_frac)
    draw.line([j0, j1], fill=(220, 38, 38), width=3)
    draw.ellipse((j1[0] - 4, j1[1] - 4, j1[0] + 4, j1[1] + 4), fill=(220, 38, 38))
    draw.text((j1[0] - 66, j1[1] - 32), "Jump\n(0 -> 0.18)", fill=(185, 28, 28), font=f_small)

    # Plot rescaled curves
    series = [
        ("linear", (100, 116, 139), 2),
        ("exp15", (59, 130, 246), 2),
        ("exp18", (16, 185, 129), 3),
        ("exp20", (139, 92, 246), 2),
    ]
    for key, col, w in series:
        pts = [plot_pt(row["r"], row[key]) for row in curves]
        draw.line(pts, fill=col, width=w, joint="curve")

    # Mark 50% active travel point on exp18
    mid_r = dz_frac + 0.5 * (1.0 - dz_frac)
    mid_y = 0.5 ** 1.8
    mp = plot_pt(mid_r, mid_y)
    draw.ellipse((mp[0] - 4, mp[1] - 4, mp[0] + 4, mp[1] + 4), fill=(16, 185, 129), outline=(6, 95, 70), width=1)
    draw.text((mp[0] + 10, mp[1] + 6), f"50% travel -> {mid_y:.2f}", fill=(6, 95, 70), font=f_small)

    # Axis labels
    draw.text((gx0 + gw / 2 - 96, gy1 + 30), "Normalized thumb distance (r / R)", fill=INK, font=f_label)
    # Rotated y-axis label
    y_txt = Image.new("RGBA", (220, 24), (255, 255, 255, 0))
    yd = ImageDraw.Draw(y_txt)
    yd.text((0, 2), "Output magnitude (0 to 1)", fill=INK, font=f_label)
    y_rot = y_txt.rotate(90, expand=True)
    img.paste(y_rot, (p2[0] + 10, int(gy0 + gh / 2 - 95)), y_rot)

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    img.save(out_path, optimize=True)


def main():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = fetch_dump_data(skill_dir)
    out_path = os.path.join(skill_dir, "media", "joystick.png")
    render(data, out_path)
    sz_kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({sz_kb:.1f} KB)")


if __name__ == "__main__":
    main()
