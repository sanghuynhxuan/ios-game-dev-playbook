#!/usr/bin/env python3
"""Generates media/ballistics.png from ProjectileBallistics.swift + main.swift --dump."""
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
        exe = os.path.join(td, "ballistics_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swifts, "-o", exe],
            check=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout)


def draw_dashed_polyline(draw, pts, fill, width=2, dash=8, gap=5):
    for i in range(len(pts) - 1):
        x0, y0 = pts[i]
        x1, y1 = pts[i + 1]
        dx, dy = x1 - x0, y1 - y0
        d = (dx * dx + dy * dy) ** 0.5
        if d < 1e-3:
            continue
        if (i % 2) == 0:
            draw.line([(x0, y0), (x1, y1)], fill=fill, width=width)


def render():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = run_swift_dump(skill_dir)

    W, H = 1200, 560
    BG = (15, 20, 30)
    PANEL_BG = (22, 29, 43)
    BORDER = (52, 65, 90)
    TEXT = (232, 238, 248)
    MUTED = (148, 163, 184)
    CYAN = (56, 204, 242)
    AMBER = (248, 180, 58)
    CORAL = (245, 102, 128)
    GREEN = (74, 222, 128)

    img = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(img)

    f_title = load_font(22)
    f_sub = load_font(14)
    f_label = load_font(13)
    f_mono = load_font(12, mono=True)

    draw.text((28, 16), "Projectile Ballistics: Analytic Arcs, Quadratic Drag & Moving-Target Lead", fill=TEXT, font=f_title)
    draw.text(
        (28, 44),
        "Left: Low arc vs high arc vs air-dragged trajectory (v0 = 26 m/s)   |   Right: Top-down moving-target lead intercept vs naive aim",
        fill=MUTED,
        font=f_sub,
    )

    left_box = (28, 76, 588, 532)
    right_box = (612, 76, 1172, 532)
    for box in (left_box, right_box):
        draw.rounded_rectangle(box, radius=10, fill=PANEL_BG, outline=BORDER, width=1)

    # --- LEFT PANEL: Side-view Arc Comparison ---
    draw.text((left_box[0] + 16, left_box[1] + 12), "Side View (X vs Altitude Y): Vacuum Arcs vs Dragged Arc", fill=TEXT, font=f_sub)
    lx0, ly0, lx1, ly1 = left_box[0] + 54, left_box[1] + 44, left_box[2] - 22, left_box[3] - 46
    draw.rectangle((lx0, ly0, lx1, ly1), fill=(15, 20, 31), outline=BORDER, width=1)

    x_min, x_max = -2.0, 52.0
    y_min, y_max = 0.0, 48.0

    def l_pt(wx, wy):
        u = (wx - x_min) / (x_max - x_min)
        v = 1.0 - (wy - y_min) / (y_max - y_min)
        return lx0 + u * (lx1 - lx0), ly0 + v * (ly1 - ly0)

    # Grid
    for gx in range(0, 45, 10):
        px, _ = l_pt(gx, 0)
        draw.line((px, ly0, px, ly1), fill=(30, 39, 58), width=1)
        draw.text((px - 8, ly1 + 6), f"{gx}", fill=MUTED, font=f_mono)
    for gy in range(0, 36, 10):
        _, py = l_pt(0, gy)
        draw.line((lx0, py, lx1, py), fill=(30, 39, 58), width=1)
        draw.text((lx0 - 30, py - 6), f"{gy}", fill=MUTED, font=f_mono)

    draw.text(((lx0 + lx1) // 2 - 42, ly1 + 24), "Distance X (m)", fill=MUTED, font=f_label)
    draw.text((left_box[0] + 10, ly0 + 4), "Y (m)", fill=MUTED, font=f_label)

    # Ground line
    g0 = l_pt(x_min, 0)
    g1 = l_pt(x_max, 0)
    draw.line((g0, g1), fill=(80, 96, 126), width=2)

    high_pts = [l_pt(p[0], p[1]) for p in data["highArc"]["points"]]
    low_pts = [l_pt(p[0], p[1]) for p in data["lowArc"]["points"]]
    drag_pts = [l_pt(p[0], p[1]) for p in data["dragArc"]["points"]]

    draw.line(high_pts, fill=AMBER, width=3)
    draw.line(low_pts, fill=CYAN, width=3)
    draw_dashed_polyline(draw, drag_pts, fill=CORAL, width=3)

    # Origin & Target markers (label cleanly to the right of Target in open space)
    org_px = l_pt(data["origin"][0], data["origin"][1])
    tgt_px = l_pt(data["target"][0], data["target"][1])
    draw.ellipse((org_px[0] - 6, org_px[1] - 6, org_px[0] + 6, org_px[1] + 6), fill=GREEN, outline=TEXT, width=1)
    draw.ellipse((tgt_px[0] - 7, tgt_px[1] - 7, tgt_px[0] + 7, tgt_px[1] + 7), fill=(255, 235, 90), outline=(20, 20, 20), width=2)
    draw.text((tgt_px[0] + 10, tgt_px[1] - 14), "Target", fill=(255, 235, 90), font=f_mono)
    draw.text((tgt_px[0] + 10, tgt_px[1] + 1), f"({data['target'][0]:.0f}, {data['target'][1]:.1f})", fill=(255, 235, 90), font=f_mono)

    # Drag landing marker + callout placed in open space under the low arch with clean leader line
    drag_land_x = data["dragArc"]["landX"]
    dl_px = l_pt(drag_land_x, 0.0)
    draw.ellipse((dl_px[0] - 5, dl_px[1] - 5, dl_px[0] + 5, dl_px[1] + 5), fill=CORAL, outline=TEXT, width=1)
    drag_lbl_pt = l_pt(8.5, 2.3)
    draw.text((drag_lbl_pt[0], drag_lbl_pt[1] - 7), f"Drag lands {drag_land_x:.1f} m", fill=CORAL, font=f_mono)
    draw.line((drag_lbl_pt[0] + 126, drag_lbl_pt[1], dl_px[0] - 7, dl_px[1] - 2), fill=CORAL, width=1)

    # Legend box top-left (sits cleanly above y=30 m high-arc apex)
    draw.rounded_rectangle((lx0 + 12, ly0 + 10, lx0 + 306, ly0 + 88), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.line((lx0 + 22, ly0 + 24, lx0 + 46, ly0 + 24), fill=CYAN, width=3)
    draw.text((lx0 + 54, ly0 + 17), f"Low arc: {data['lowArc']['angleDeg']:.1f} deg, t={data['lowArc']['flightTime']:.2f}s", fill=TEXT, font=f_mono)
    draw.line((lx0 + 22, ly0 + 46, lx0 + 46, ly0 + 46), fill=AMBER, width=3)
    draw.text((lx0 + 54, ly0 + 39), f"High arc: {data['highArc']['angleDeg']:.1f} deg, t={data['highArc']['flightTime']:.2f}s", fill=TEXT, font=f_mono)
    draw.line((lx0 + 22, ly0 + 68, lx0 + 46, ly0 + 68), fill=CORAL, width=3)
    draw.text((lx0 + 54, ly0 + 61), f"Air drag (k={data['dragArc']['dragCoeff']:.3f}): falls short", fill=CORAL, font=f_mono)

    # --- RIGHT PANEL: Top-Down Moving-Target Lead Intercept ---
    draw.text((right_box[0] + 16, right_box[1] + 12), "Top-Down (XZ): Moving-Target Lead Intercept vs Naive Aim", fill=TEXT, font=f_sub)
    rx0, ry0, rx1, ry1 = right_box[0] + 54, right_box[1] + 44, right_box[2] - 22, right_box[3] - 46
    draw.rectangle((rx0, ry0, rx1, ry1), fill=(15, 20, 31), outline=BORDER, width=1)

    rx_min, rx_max = -2.0, 30.0
    rz_min, rz_max = -18.0, 12.0

    def r_pt(wx, wz):
        u = (wx - rx_min) / (rx_max - rx_min)
        v = 1.0 - (wz - rz_min) / (rz_max - rz_min)
        return rx0 + u * (rx1 - rx0), ry0 + v * (ry1 - ry0)

    for gx in range(0, 31, 5):
        px, _ = r_pt(gx, 0)
        draw.line((px, ry0, px, ry1), fill=(30, 39, 58), width=1)
        draw.text((px - 8, ry1 + 6), f"{gx}", fill=MUTED, font=f_mono)
    for gz in range(-15, 11, 5):
        _, py = r_pt(0, gz)
        draw.line((rx0, py, rx1, py), fill=(30, 39, 58), width=1)
        if gz <= 5:
            draw.text((rx0 - 34, py - 6), f"{gz:+d}", fill=MUTED, font=f_mono)

    draw.text(((rx0 + rx1) // 2 - 42, ry1 + 24), "World X (m)", fill=MUTED, font=f_label)
    draw.text((right_box[0] + 10, ry0 + 4), "Z (m)", fill=MUTED, font=f_label)

    ls = data["leadScenario"]
    tgt_pts = [r_pt(p[0], p[1]) for p in ls["targetPath"]]
    lead_pts = [r_pt(p[0], p[1]) for p in ls["leadPath"]]
    naive_pts = [r_pt(p[0], p[1]) for p in ls["naivePath"]]

    # Draw paths
    draw.line(tgt_pts, fill=AMBER, width=3)
    draw.line(lead_pts, fill=CYAN, width=3)
    draw_dashed_polyline(draw, naive_pts, fill=CORAL, width=3)

    # Show miss gap between naive impact and where target actually is at t = naiveFlightTime
    naive_imp_px = r_pt(ls["naiveImpact"][0], ls["naiveImpact"][1])
    tgt_at_naive_px = r_pt(ls["targetAtNaiveImpact"][0], ls["targetAtNaiveImpact"][1])
    draw.line((naive_imp_px, tgt_at_naive_px), fill=(255, 120, 140), width=2)
    draw.ellipse((tgt_at_naive_px[0] - 5, tgt_at_naive_px[1] - 5, tgt_at_naive_px[0] + 5, tgt_at_naive_px[1] + 5), fill=AMBER, outline=TEXT, width=1)
    mid_miss = ((naive_imp_px[0] + tgt_at_naive_px[0]) * 0.5, (naive_imp_px[1] + tgt_at_naive_px[1]) * 0.5)
    draw.text((mid_miss[0] + 8, mid_miss[1] - 6), f"Naive miss: {ls['naiveMissDist']:.1f} m", fill=CORAL, font=f_mono)

    # Shooter, Target start, and Intercept point
    sh_px = r_pt(ls["shooter"][0], ls["shooter"][1])
    ts_px = r_pt(ls["targetStart"][0], ls["targetStart"][1])
    ic_px = r_pt(ls["intercept"][0], ls["intercept"][1])

    draw.ellipse((sh_px[0] - 6, sh_px[1] - 6, sh_px[0] + 6, sh_px[1] + 6), fill=GREEN, outline=TEXT, width=1)
    draw.text((sh_px[0] + 10, sh_px[1] - 18), "Shooter (0, 0)", fill=GREEN, font=f_mono)

    draw.ellipse((ts_px[0] - 6, ts_px[1] - 6, ts_px[0] + 6, ts_px[1] + 6), fill=CORAL, outline=TEXT, width=1)
    draw.text((ts_px[0] - 72, ts_px[1] + 10), "Target @ t=0", fill=AMBER, font=f_mono)

    draw.ellipse((ic_px[0] - 8, ic_px[1] - 8, ic_px[0] + 8, ic_px[1] + 8), fill=(255, 240, 90), outline=(20, 20, 20), width=2)
    draw.text((ic_px[0] + 12, ic_px[1] - 12), f"Intercept", fill=(255, 240, 90), font=f_mono)
    draw.text((ic_px[0] + 12, ic_px[1] + 4), f"t={ls['interceptTime']:.2f}s", fill=(255, 240, 90), font=f_mono)

    # Right legend
    draw.rounded_rectangle((rx0 + 12, ry0 + 12, rx0 + 260, ry0 + 96), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.line((rx0 + 22, ry0 + 28, rx0 + 46, ry0 + 28), fill=CYAN, width=3)
    draw.text((rx0 + 54, ry0 + 21), "Lead shot (exact hit)", fill=TEXT, font=f_mono)
    draw.line((rx0 + 22, ry0 + 52, rx0 + 46, ry0 + 52), fill=AMBER, width=3)
    draw.text((rx0 + 54, ry0 + 45), "Moving target path", fill=TEXT, font=f_mono)
    draw.line((rx0 + 22, ry0 + 76, rx0 + 46, ry0 + 76), fill=CORAL, width=3)
    draw.text((rx0 + 54, ry0 + 69), "Naive aim at t=0 (miss)", fill=CORAL, font=f_mono)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "ballistics.png")
    img.save(out_path, format="PNG", optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    render()
