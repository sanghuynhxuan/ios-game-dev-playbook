#!/usr/bin/env python3
import sys
sys.dont_write_bytecode = True

import json
import math
import os
import subprocess
import tempfile
import numpy as np
from PIL import Image, ImageDraw, ImageFont


def load_font(size: int, bold: bool = False):
    candidates = [
        "/System/Library/Fonts/Helvetica.ttc",
        "/System/Library/Fonts/HelveticaNeue.ttc",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    ]
    for path in candidates:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size=size, index=1 if (bold and path.endswith(".ttc")) else 0)
            except Exception:
                try:
                    return ImageFont.truetype(path, size=size)
                except Exception:
                    pass
    return ImageFont.load_default()


def fetch_swift_dump(skill_dir: str) -> dict:
    with tempfile.TemporaryDirectory() as td:
        exe = os.path.join(td, "spatial_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(skill_dir, "SpatialAudio3D.swift"),
            os.path.join(skill_dir, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def text_width(draw, text, font):
    bbox = draw.textbbox((0, 0), text, font=font)
    return bbox[2] - bbox[0]


def draw_dashed_line(draw, x0, y0, x1, y1, color, dash=6, gap=5, width=2):
    dx = x1 - x0
    dy = y1 - y0
    dist = math.hypot(dx, dy)
    if dist < 1e-6:
        return
    ux, uy = dx / dist, dy / dist
    d = 0.0
    while d < dist:
        e = min(d + dash, dist)
        draw.line([(x0 + ux * d, y0 + uy * d), (x0 + ux * e, y0 + uy * e)], fill=color, width=width)
        d += dash + gap


def draw_polyline(draw, pts, color, width=3, dashed=False):
    if not dashed:
        draw.line(pts, fill=color, width=width, joint="curve")
    else:
        for i in range(0, len(pts) - 1, 2):
            if i + 1 < len(pts):
                draw.line([pts[i], pts[i + 1]], fill=color, width=width)


def main():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = fetch_swift_dump(skill_dir)

    W, H = 1160, 620
    bg = (14, 18, 27)
    card = (22, 28, 41)
    border = (52, 65, 88)
    grid_c = (38, 48, 66)
    text_hi = (236, 241, 250)
    text_mid = (165, 179, 204)
    text_dim = (122, 138, 166)

    c_cyan = (64, 196, 232)
    c_green = (72, 204, 138)
    c_amber = (242, 182, 64)
    c_coral = (238, 96, 92)
    c_purple = (166, 126, 244)
    c_white = (224, 232, 244)

    img = Image.new("RGB", (W, H), bg)
    draw = ImageDraw.Draw(img)

    f_title = load_font(22, bold=True)
    f_sub = load_font(14, bold=False)
    f_head = load_font(16, bold=True)
    f_label = load_font(12, bold=True)
    f_small = load_font(11, bold=False)

    draw.text((24, 14), "3D Spatial Audio: Distance Rolloff, Constant-Power Panning & Sound Cones", fill=text_hi, font=f_title)
    draw.text((24, 43), "Evaluated directly from SpatialAudio3D.swift --dump (Foundation + simd, zero AVFoundation)", fill=text_mid, font=f_sub)

    left_card = (24, 72, 576, 596)
    right_card = (594, 72, 1136, 596)
    draw.rounded_rectangle(left_card, radius=10, fill=card, outline=border, width=2)
    draw.rounded_rectangle(right_card, radius=10, fill=card, outline=border, width=2)

    # ---------------- LEFT PANEL: Distance Rolloff Curves ----------------
    draw.text((40, 86), "1. Distance Attenuation Models (ref = 2 m, max = 30 m)", fill=text_hi, font=f_head)

    # Dedicated legend row
    l_leg = [
        ("Inverse Clamped (1.0)", c_cyan),
        ("Linear (1.0)", c_green),
        ("Exponential (1.5)", c_coral),
    ]
    lx = 42
    for lab, col in l_leg:
        draw.line([(lx, 118), (lx + 16, 118)], fill=col, width=3)
        draw.text((lx + 21, 112), lab, fill=text_mid, font=f_small)
        lx += text_width(draw, lab, f_small) + 34

    lx0, ly0, lx1, ly1 = 84, 148, 552, 526
    d_max = 35.0

    def dx(d_val):
        return lx0 + (d_val / d_max) * (lx1 - lx0)

    def dy(g_val):
        return ly1 - g_val * (ly1 - ly0)

    # Grid lines
    for tick in [0.0, 0.25, 0.5, 0.75, 1.0]:
        y = dy(tick)
        draw.line([(lx0, y), (lx1, y)], fill=grid_c, width=1)
        lbl = f"{tick:.2f}"
        draw.text((lx0 - text_width(draw, lbl, f_small) - 8, y - 6), lbl, fill=text_mid, font=f_small)
    for dtick in [0, 5, 10, 15, 20, 25, 30, 35]:
        x = dx(dtick)
        draw.line([(x, ly0), (x, ly1)], fill=grid_c, width=1)
        lbl = f"{dtick}m"
        draw.text((x - text_width(draw, lbl, f_small) / 2, ly1 + 8), lbl, fill=text_mid, font=f_small)
    draw.line([(lx0, ly0), (lx0, ly1)], fill=text_dim, width=2)
    draw.line([(lx0, ly1), (lx1, ly1)], fill=text_dim, width=2)
    draw.text((34, 134), "Gain", fill=text_mid, font=f_small)
    draw.text((274, ly1 + 28), "Distance from Listener (meters)", fill=text_mid, font=f_small)

    # Vertical ref & max markers (labels cleanly above the 1.00 line)
    ref_x = dx(data["ref_distance"])
    max_x = dx(data["max_distance"])
    draw_dashed_line(draw, ref_x, ly0, ref_x, ly1, c_amber, dash=5, gap=4, width=2)
    draw.text((ref_x + 4, ly0 - 15), "ref=2m (clamp)", fill=c_amber, font=f_small)
    draw_dashed_line(draw, max_x, ly0, max_x, ly1, c_purple, dash=5, gap=4, width=2)
    max_lbl = "max=30m"
    draw.text((max_x - text_width(draw, max_lbl, f_small) / 2, ly0 - 15), max_lbl, fill=c_purple, font=f_small)

    dists = data["distances"]
    pts_inv = [(dx(d), dy(g)) for d, g in zip(dists, data["inverse"])]
    pts_lin = [(dx(d), dy(g)) for d, g in zip(dists, data["linear"])]
    pts_exp = [(dx(d), dy(g)) for d, g in zip(dists, data["exponential"])]

    draw_polyline(draw, pts_inv, c_cyan, width=3)
    draw_polyline(draw, pts_lin, c_green, width=3)
    draw_polyline(draw, pts_exp, c_coral, width=3)

    # Key callout dots
    # Inverse 2*ref = 4m -> 0.50
    ix4, iy4 = dx(4.0), dy(0.5)
    draw.ellipse((ix4 - 4, iy4 - 4, ix4 + 4, iy4 + 4), fill=c_cyan, outline=text_hi)
    draw.text((ix4 + 8, iy4 - 16), "Inverse @4m = 0.50", fill=c_cyan, font=f_small)

    # Linear mid = 16m -> 0.50
    lx16, ly16 = dx(16.0), dy(0.5)
    draw.ellipse((lx16 - 4, ly16 - 4, lx16 + 4, ly16 + 4), fill=c_green, outline=text_hi)
    draw.text((lx16 + 8, ly16 - 14), "Linear @16m = 0.50", fill=c_green, font=f_small)

    # Linear max = 30m -> 0.00 (placed cleanly in open space above curves with leader tick)
    lx30, ly30 = dx(30.0), dy(0.0)
    draw.ellipse((lx30 - 4, ly30 - 4, lx30 + 4, ly30 + 4), fill=c_green, outline=text_hi)
    lin0_lbl = "Linear @30m = 0"
    lin0_w = text_width(draw, lin0_lbl, f_small)
    lin0_x = dx(29.3) - lin0_w
    lin0_y = dy(0.35)
    draw.line([(dx(28.6), lin0_y + 15), (lx30 - 2, ly30 - 5)], fill=c_green, width=1)
    draw.text((lin0_x, lin0_y), lin0_lbl, fill=c_green, font=f_small)

    draw.text((40, 574), "Inverse never hits zero (realistic outdoor); Linear guarantees clean cutoff at maxDistance.", fill=text_dim, font=f_small)

    # ---------------- RIGHT TOP: Constant-Power Azimuth Panning ----------------
    draw.text((610, 86), "2a. Constant-Power Stereo Panning (Azimuth Sweep)", fill=text_hi, font=f_head)

    r_leg = [
        ("Left Gain (cos)", c_cyan),
        ("Right Gain (sin)", c_coral),
        ("L^2 + R^2 = 1.0", c_white),
    ]
    rx = 612
    for lab, col in r_leg:
        draw.line([(rx, 118), (rx + 16, 118)], fill=col, width=3)
        draw.text((rx + 21, 112), lab, fill=text_mid, font=f_small)
        rx += text_width(draw, lab, f_small) + 34

    ax0, ay0, ax1, ay1 = 656, 144, 1112, 294

    def ax(deg):
        return ax0 + ((deg + 180.0) / 360.0) * (ax1 - ax0)

    def ay(g):
        return ay1 - g * (ay1 - ay0)

    for tick in [0.0, 0.5, 1.0]:
        y = ay(tick)
        draw.line([(ax0, y), (ax1, y)], fill=grid_c, width=1)
        lbl = f"{tick:.1f}"
        draw.text((ax0 - text_width(draw, lbl, f_small) - 8, y - 6), lbl, fill=text_mid, font=f_small)
    for deg in [-180, -90, 0, 90, 180]:
        x = ax(deg)
        draw.line([(x, ay0), (x, ay1)], fill=grid_c, width=1)
        lbl = {0: "0 (Ahead)", -90: "-90 (L)", 90: "+90 (R)", -180: "-180", 180: "+180"}[deg]
        draw.text((x - text_width(draw, lbl, f_small) / 2, ay1 + 6), lbl, fill=text_mid, font=f_small)
    draw.line([(ax0, ay0), (ax0, ay1)], fill=text_dim, width=2)
    draw.line([(ax0, ay1), (ax1, ay1)], fill=text_dim, width=2)

    azs = data["azimuth_deg"]
    pts_pwr = [(ax(a), ay(p)) for a, p in zip(azs[::3], data["power_sum"][::3])]
    pts_pl = [(ax(a), ay(g)) for a, g in zip(azs, data["pan_left"])]
    pts_pr = [(ax(a), ay(g)) for a, g in zip(azs, data["pan_right"])]

    draw_polyline(draw, pts_pwr, c_white, width=2, dashed=True)
    draw_polyline(draw, pts_pl, c_cyan, width=3)
    draw_polyline(draw, pts_pr, c_coral, width=3)

    # Mark center crossover at 0 deg (0.7071) with label centered cleanly below in open space
    cx0, cy7 = ax(0.0), ay(0.7071)
    draw.ellipse((cx0 - 4, cy7 - 4, cx0 + 4, cy7 + 4), fill=text_hi)
    eq_txt = "0.707 each"
    eq_tw = text_width(draw, eq_txt, f_small)
    lbl_y = ay(0.30)
    draw.line([(cx0, cy7 + 6), (cx0, lbl_y - 3)], fill=text_hi, width=1)
    draw.text((cx0 - eq_tw / 2, lbl_y), eq_txt, fill=text_hi, font=f_small)

    # ---------------- RIGHT BOTTOM: Polar Directional Sound Cone ----------------
    draw.line([(610, 326), (1120, 326)], fill=border, width=1)
    draw.text((610, 338), "2b. Directional Sound Cone (Top-Down Polar Gain)", fill=text_hi, font=f_head)
    draw.text((610, 358), "Inner = 60 deg (gain 1.0), Outer = 140 deg -> outerGain = 0.20", fill=text_dim, font=f_small)

    # Polar center on left half of bottom panel, annotations on right half
    pcx, pcy = 774, 480
    pr = 92.0

    # Concentric reference circles (0.2, 0.5, 1.0)
    for rad_f, r_lbl in [(0.2, "0.2"), (0.6, "0.6"), (1.0, "1.0")]:
        rr = pr * rad_f
        draw.ellipse((pcx - rr, pcy - rr, pcx + rr, pcy + rr), outline=grid_c, width=1)
        draw.text((pcx + rr + 3, pcy + 2), r_lbl, fill=text_dim, font=f_small)

    # Crosshairs
    draw.line([(pcx - pr - 8, pcy), (pcx + pr + 8, pcy)], fill=grid_c, width=1)
    draw.line([(pcx, pcy - pr - 8), (pcx, pcy + pr + 8)], fill=grid_c, width=1)

    # Polar gain curve from Swift dump (drawn first, then cone guide rays on top)
    polar_pts = []
    for deg, cg in zip(azs, data["cone_polar"]):
        rad = math.radians(deg)
        rr = pr * cg
        polar_pts.append((pcx + math.sin(rad) * rr, pcy - math.cos(rad) * rr))
    draw.polygon(polar_pts, fill=(32, 62, 82), outline=c_cyan)

    # Draw inner and outer cone guide rays (pointing UP = forward -Z = 0 deg)
    inner_half = math.radians(data["cone_inner_deg"] * 0.5)
    outer_half = math.radians(data["cone_outer_deg"] * 0.5)
    for sign in (-1.0, 1.0):
        ang_in = sign * inner_half
        draw_dashed_line(
            draw, pcx, pcy,
            pcx + math.sin(ang_in) * (pr + 6),
            pcy - math.cos(ang_in) * (pr + 6),
            c_green, dash=4, gap=3, width=2
        )
        ang_out = sign * outer_half
        draw_dashed_line(
            draw, pcx, pcy,
            pcx + math.sin(ang_out) * (pr + 6),
            pcy - math.cos(ang_out) * (pr + 6),
            c_amber, dash=4, gap=3, width=2
        )

    draw_polyline(draw, polar_pts, c_cyan, width=3)

    # Source icon at center + forward arrow
    draw.ellipse((pcx - 5, pcy - 5, pcx + 5, pcy + 5), fill=c_coral, outline=text_hi)
    draw.text((pcx - 24, pcy - pr - 18), "Aim (0 deg)", fill=c_green, font=f_small)
    draw.text((pcx - 36, pcy + pr + 4), "Behind (180 deg)", fill=text_dim, font=f_small)

    # Clean explanation block to the right of the polar plot
    info_x = 922
    info_y = 404
    draw.text((info_x, info_y), "Cone Zones", fill=text_hi, font=f_label)
    notes = [
        (c_green, "Inner (<=30 deg): 1.00"),
        (c_amber, "Roll (30..70 deg): lerp"),
        (c_cyan, "Outer (>=70 deg): 0.20"),
        (c_coral, "Source @ origin"),
    ]
    for idx, (col, txt) in enumerate(notes):
        yy = info_y + 22 + idx * 22
        draw.rounded_rectangle((info_x, yy + 2, info_x + 10, yy + 12), radius=2, fill=col)
        draw.text((info_x + 16, yy), txt, fill=text_mid, font=f_small)

    draw.text((info_x, info_y + 116), "Doppler Safety", fill=text_hi, font=f_label)
    draw.text((info_x, info_y + 136), "Clamped [0.5x, 2.0x]", fill=text_mid, font=f_small)
    draw.text((info_x, info_y + 153), "Zero Mach-1 NaN/Inf", fill=text_dim, font=f_small)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "spatial-audio.png")
    img.save(out_path, optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    main()
