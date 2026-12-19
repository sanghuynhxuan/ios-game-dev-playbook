#!/usr/bin/env python3
"""Generates media/vehicle.png from ArcadeVehicle.swift + main.swift --dump."""
import json
import math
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
        exe = os.path.join(td, "vehicle_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swifts, "-o", exe],
            check=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout)


def draw_dashed_h(draw, x0, x1, y, fill, width=1, dash=7, gap=5):
    x = x0
    while x < x1:
        draw.line((x, y, min(x + dash, x1), y), fill=fill, width=width)
        x += dash + gap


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
    GREEN = (74, 222, 128)
    MAGENTA = (238, 108, 196)

    img = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(img)

    f_title = load_font(22)
    f_sub = load_font(14)
    f_label = load_font(13)
    f_mono = load_font(12, mono=True)

    draw.text((28, 16), "Arcade Vehicle Physics: Grip vs Drift Turn & Timed Boost", fill=TEXT, font=f_title)
    draw.text(
        (28, 44),
        "Left: Top-down XZ hairpin trajectories with heading slip arrows and boost zone   |   Right: Speed & slip-angle telemetry",
        fill=MUTED,
        font=f_sub,
    )

    left_box = (28, 76, 588, 532)
    right_box = (612, 76, 1172, 532)
    for box in (left_box, right_box):
        draw.rounded_rectangle(box, radius=10, fill=PANEL_BG, outline=BORDER, width=1)

    grip = data["grip"]
    drift = data["drift"]

    # --- LEFT PANEL: Top-Down XZ Hairpin Trajectories ---
    draw.text((left_box[0] + 16, left_box[1] + 12), "Top-Down Hairpin Trajectories (XZ Ground Plane)", fill=TEXT, font=f_sub)
    lx0, ly0, lx1, ly1 = left_box[0] + 54, left_box[1] + 44, left_box[2] - 22, left_box[3] - 46
    draw.rectangle((lx0, ly0, lx1, ly1), fill=(15, 20, 31), outline=BORDER, width=1)

    all_x = [p["x"] for p in grip] + [p["x"] for p in drift]
    all_z = [p["z"] for p in grip] + [p["z"] for p in drift]
    pad = 8.0
    x_min, x_max = min(all_x) - pad, max(all_x) + pad
    z_min, z_max = min(all_z) - pad, max(all_z) + pad
    # Preserve aspect ratio so curves are not distorted
    span_x = x_max - x_min
    span_z = z_max - z_min
    box_w = lx1 - lx0
    box_h = ly1 - ly0
    scale = min(box_w / max(span_x, 1e-3), box_h / max(span_z, 1e-3))
    cx_w = 0.5 * (x_min + x_max)
    cz_w = 0.5 * (z_min + z_max)
    cx_p = 0.5 * (lx0 + lx1)
    cz_p = 0.5 * (ly0 + ly1)

    def l_pt(wx, wz):
        return cx_p + (wx - cx_w) * scale, cz_p - (wz - cz_w) * scale

    # Grid lines every 15 m
    gx_start = int(math.floor((cx_w - (box_w * 0.5) / scale) / 15.0)) * 15
    gx_end = int(math.ceil((cx_w + (box_w * 0.5) / scale) / 15.0)) * 15
    for gx in range(gx_start, gx_end + 1, 15):
        px, _ = l_pt(gx, cz_w)
        if lx0 + 4 <= px <= lx1 - 4:
            draw.line((px, ly0, px, ly1), fill=(30, 39, 58), width=1)
            draw.text((px - 10, ly1 + 6), f"{gx}", fill=MUTED, font=f_mono)

    gz_start = int(math.floor((cz_w - (box_h * 0.5) / scale) / 15.0)) * 15
    gz_end = int(math.ceil((cz_w + (box_h * 0.5) / scale) / 15.0)) * 15
    for gz in range(gz_start, gz_end + 1, 15):
        _, py = l_pt(cx_w, gz)
        if ly0 + 4 <= py <= ly1 - 4:
            draw.line((lx0, py, lx1, py), fill=(30, 39, 58), width=1)
            if py > ly0 + 22:
                draw.text((lx0 - 34, py - 6), f"{gz}", fill=MUTED, font=f_mono)

    draw.text(((lx0 + lx1) // 2 - 42, ly1 + 24), "World X (m)", fill=MUTED, font=f_label)
    draw.text((left_box[0] + 8, ly0 + 4), "Z (m)", fill=MUTED, font=f_label)

    # Grip trajectory
    grip_pts = [l_pt(p["x"], p["z"]) for p in grip]
    draw.line(grip_pts, fill=CYAN, width=3)

    # Drift trajectory colored by phase (normal / drift / boost)
    for i in range(len(drift) - 1):
        p0 = drift[i]
        p1 = drift[i + 1]
        c0 = l_pt(p0["x"], p0["z"])
        c1 = l_pt(p1["x"], p1["z"])
        if p0["boostActive"]:
            col = GREEN
            w = 5
        elif p0["isDrifting"]:
            col = AMBER
            w = 4
        else:
            col = MAGENTA
            w = 3
        draw.line((c0, c1), fill=col, width=w)

    # Draw nose-heading arrows along drift arc to visualize slip angle
    for i in range(8, len(drift), 10):
        p = drift[i]
        if p["isDrifting"]:
            c0 = l_pt(p["x"], p["z"])
            hx = math.cos(p["heading"])
            hz = math.sin(p["heading"])
            c1 = (c0[0] + hx * 18.0, c0[1] - hz * 18.0)
            draw.line((c0, c1), fill=(255, 240, 140), width=2)
            draw.ellipse((c0[0] - 3, c0[1] - 3, c0[0] + 3, c0[1] + 3), fill=(255, 240, 140))

    # Start & end markers
    st_px = l_pt(grip[0]["x"], grip[0]["z"])
    draw.ellipse((st_px[0] - 6, st_px[1] - 6, st_px[0] + 6, st_px[1] + 6), fill=TEXT, outline=(20, 20, 20), width=2)
    draw.text((st_px[0] + 8, st_px[1] + 8), "Start (24 m/s)", fill=TEXT, font=f_mono)

    # Legend top-left
    draw.rounded_rectangle((lx0 + 10, ly0 + 10, lx0 + 258, ly0 + 104), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    items = [
        (CYAN, "Grip turn (no drift)"),
        (AMBER, "Drift phase (low lat grip)"),
        (GREEN, "Post-drift boost zone"),
        ((255, 240, 140), "Nose heading (slip angle)"),
    ]
    for idx, (col, lbl) in enumerate(items):
        yy = ly0 + 24 + idx * 20
        draw.line((lx0 + 20, yy, lx0 + 44, yy), fill=col, width=3)
        draw.text((lx0 + 52, yy - 7), lbl, fill=TEXT, font=f_mono)

    # --- RIGHT PANEL: Stacked Telemetry Curves ---
    draw.text((right_box[0] + 16, right_box[1] + 12), "Telemetry Over Time: Speed (Top) & Slip Angle / Meter (Bottom)", fill=TEXT, font=f_sub)

    t_max = max(p["t"] for p in drift)
    base_top = data["baseTopSpeed"]
    boost_top = data["boostTopSpeed"]
    slip_thresh = data["slipThresholdDeg"]

    # Top chart: Speed (m/s)
    tx0, ty0, tx1, ty1 = right_box[0] + 54, right_box[1] + 44, right_box[2] - 22, right_box[1] + 226
    draw.rectangle((tx0, ty0, tx1, ty1), fill=(15, 20, 31), outline=BORDER, width=1)

    spd_min, spd_max = 12.0, 40.0

    def spd_pt(t, spd):
        u = t / max(t_max, 1e-4)
        v = 1.0 - (spd - spd_min) / (spd_max - spd_min)
        return tx0 + u * (tx1 - tx0), ty0 + v * (ty1 - ty0)

    # Shade boost active window in both charts
    boost_ts = [p["t"] for p in drift if p["boostActive"]]
    bx0, by0, bx1, by1 = right_box[0] + 54, right_box[1] + 256, right_box[2] - 22, right_box[3] - 46
    draw.rectangle((bx0, by0, bx1, by1), fill=(15, 20, 31), outline=BORDER, width=1)

    if boost_ts:
        b_start_x = tx0 + (min(boost_ts) / t_max) * (tx1 - tx0)
        b_end_x = tx0 + (max(boost_ts) / t_max) * (tx1 - tx0)
        draw.rectangle((b_start_x, ty0 + 1, b_end_x, ty1 - 1), fill=(22, 54, 42))
        draw.rectangle((b_start_x, by0 + 1, b_end_x, by1 - 1), fill=(22, 54, 42))
        draw.text((b_start_x + 6, ty0 + 8), "BOOST", fill=GREEN, font=f_mono)

    # Speed grid & baseTopSpeed reference
    for sv in (16, 22, 28, 34):
        _, yy = spd_pt(0, sv)
        draw.line((tx0, yy, tx1, yy), fill=(30, 39, 58), width=1)
        draw.text((tx0 - 34, yy - 6), f"{sv}", fill=MUTED, font=f_mono)
    _, y_base = spd_pt(0, base_top)
    draw_dashed_h(draw, tx0, tx1, y_base, fill=(120, 140, 170), width=1)
    draw.text((tx0 + 8, y_base - 15), f"Base top ({base_top:.0f} m/s)", fill=MUTED, font=f_mono)

    grip_spd_pts = [spd_pt(p["t"], p["speed"]) for p in grip]
    drift_spd_pts = [spd_pt(p["t"], p["speed"]) for p in drift]
    draw.line(grip_spd_pts, fill=CYAN, width=2)
    draw.line(drift_spd_pts, fill=GREEN, width=3)
    draw.text((right_box[0] + 10, ty0 + 4), "m/s", fill=MUTED, font=f_label)

    # Top chart legend in bottom-right clear area
    draw.rounded_rectangle((tx1 - 160, ty1 - 48, tx1 - 8, ty1 - 8), radius=4, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.line((tx1 - 150, ty1 - 36, tx1 - 128, ty1 - 36), fill=GREEN, width=3)
    draw.text((tx1 - 122, ty1 - 43), "Drift + Boost", fill=TEXT, font=f_mono)
    draw.line((tx1 - 150, ty1 - 18, tx1 - 128, ty1 - 18), fill=CYAN, width=2)
    draw.text((tx1 - 122, ty1 - 25), "Grip Turn", fill=MUTED, font=f_mono)

    # Bottom chart: |Slip Angle| (deg) + Boost Meter (%)
    slip_max = 58.0

    def slip_pt(t, deg):
        u = t / max(t_max, 1e-4)
        v = 1.0 - min(deg, slip_max) / slip_max
        return bx0 + u * (bx1 - bx0), by0 + v * (by1 - by0)

    for dg in (0, 15, 30, 45):
        _, yy = slip_pt(0, dg)
        draw.line((bx0, yy, bx1, yy), fill=(30, 39, 58), width=1)
        draw.text((bx0 - 34, yy - 6), f"{dg}", fill=MUTED, font=f_mono)

    for tv in (0, 1, 2, 3):
        xx = bx0 + (tv / t_max) * (bx1 - bx0)
        draw.line((xx, by0, xx, by1), fill=(30, 39, 58), width=1)
        draw.line((xx, ty0, xx, ty1), fill=(30, 39, 58), width=1)
        draw.text((xx - 6, by1 + 6), f"{tv}s", fill=MUTED, font=f_mono)

    _, y_th = slip_pt(0, slip_thresh)
    draw_dashed_h(draw, bx0, bx1, y_th, fill=(240, 130, 130), width=1)
    draw.text((bx1 - 188, y_th - 15), f"Charge thresh ({slip_thresh:.1f} deg)", fill=(240, 140, 140), font=f_mono)

    grip_slip_pts = [slip_pt(p["t"], abs(p["slipDeg"])) for p in grip]
    drift_slip_pts = [slip_pt(p["t"], abs(p["slipDeg"])) for p in drift]
    meter_pts = [slip_pt(p["t"], p["driftMeter"] * 45.0) for p in drift]

    draw.line(grip_slip_pts, fill=CYAN, width=2)
    draw.line(drift_slip_pts, fill=AMBER, width=3)
    draw.line(meter_pts, fill=MAGENTA, width=2)

    draw.text((right_box[0] + 10, by0 + 4), "deg", fill=MUTED, font=f_label)
    draw.text(((bx0 + bx1) // 2 - 32, by1 + 24), "Time (s)", fill=MUTED, font=f_label)

    # Bottom chart legend in top-right clear area
    draw.rounded_rectangle((bx1 - 208, by0 + 8, bx1 - 8, by0 + 50), radius=4, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.line((bx1 - 198, by0 + 20, bx1 - 176, by0 + 20), fill=AMBER, width=3)
    draw.text((bx1 - 170, by0 + 13), "|Slip| Drift (deg)", fill=TEXT, font=f_mono)
    draw.line((bx1 - 198, by0 + 38, bx1 - 176, by0 + 38), fill=MAGENTA, width=2)
    draw.text((bx1 - 170, by0 + 31), "Boost Meter (0..100%)", fill=MAGENTA, font=f_mono)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "vehicle.png")
    img.save(out_path, format="PNG", optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    render()
