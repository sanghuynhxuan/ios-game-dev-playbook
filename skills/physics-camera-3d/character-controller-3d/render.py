#!/usr/bin/env python3
"""Render media/controller3d.png directly from the Swift simulation via --dump."""
import json
import os
import subprocess
import sys
import tempfile
import numpy as np
from PIL import Image, ImageDraw, ImageFont

sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))


def run_swift_dump():
    with tempfile.TemporaryDirectory() as td:
        exe = os.path.join(td, "char3d_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(HERE, "CharacterController3D.swift"),
            os.path.join(HERE, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def load_font(size):
    candidates = [
        "/System/Library/Fonts/SFNS.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
    ]
    for path in candidates:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size)
            except OSError:
                pass
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def draw_dashed_polyline(draw, pts, color, width, dash=10, gap=7):
    for i in range(len(pts) - 1):
        x0, y0 = pts[i]
        x1, y1 = pts[i + 1]
        dx, dy = x1 - x0, y1 - y0
        length = float(np.hypot(dx, dy))
        if length < 1e-6:
            continue
        ux, uy = dx / length, dy / length
        pos = 0.0
        while pos < length:
            end = min(length, pos + dash)
            draw.line([(x0 + ux * pos, y0 + uy * pos), (x0 + ux * end, y0 + uy * end)], fill=color, width=width)
            pos += dash + gap


def draw_capsule_outline(draw, map_fn, cx, feet_y, radius, half_h, color, width):
    # Capsule total height = 2*(half_h + radius), centered horizontally at cx.
    x_l, y_top = map_fn(cx - radius, feet_y + 2 * (half_h + radius))
    x_r, y_bot = map_fn(cx + radius, feet_y)
    r_px = (x_r - x_l) * 0.5
    draw.rounded_rectangle([(x_l, y_top), (x_r, y_bot)], radius=r_px, outline=color, width=width)


def render():
    data = run_swift_dump()

    S = 2
    W, H = 1160, 480
    BG = (15, 19, 26)
    PANEL_BG = (22, 28, 38)
    TERRAIN_FILL = (40, 50, 66)
    TERRAIN_EDGE = (148, 163, 184)
    GRID = (35, 44, 58)
    AXIS = (130, 145, 165)
    TEXT = (232, 238, 246)
    MUTED = (160, 174, 192)

    TEAL = (52, 211, 153)
    AMBER = (251, 191, 36)
    CORAL = (248, 113, 113)
    BLUE = (96, 165, 250)

    img = Image.new("RGB", (W * S, H * S), BG)
    d = ImageDraw.Draw(img)

    f_title = load_font(20 * S)
    f_sub = load_font(13 * S)
    f_lbl = load_font(12 * S)
    f_tick = load_font(11 * S)

    d.text((28 * S, 14 * S), "3D Capsule Character Controller: Ramps, Auto-Step-Up, Ground Snap & Steep Wall Stop", font=f_title, fill=TEXT)
    d.text((28 * S, 40 * S), "Side-view cross-section (capsule r = 0.35 m, total height = 1.80 m, maxSlope = 45 deg, stepHeight = 0.35 m)", font=f_sub, fill=MUTED)

    x0, y0, x1, y1 = 68, 70, 1128, 412
    d.rounded_rectangle([(x0 * S, y0 * S), (x1 * S, y1 * S)], radius=8 * S, fill=PANEL_BG, outline=GRID, width=S)

    wx_min, wx_max = 0.0, 21.0
    wy_min, wy_max = -0.3, 5.4

    def map_pt(wx, wy):
        px = x0 + ((wx - wx_min) / (wx_max - wx_min)) * (x1 - x0)
        py = y1 - ((wy - wy_min) / (wy_max - wy_min)) * (y1 - y0)
        return (px * S, py * S)

    # Grid lines
    for gx in range(0, 22, 2):
        px, _ = map_pt(gx, wy_min)
        d.line([(px, y0 * S), (px, y1 * S)], fill=GRID, width=S)
        d.text((px, (y1 + 8) * S), f"{gx}m", font=f_tick, fill=MUTED, anchor="mt")
    for gy in [0, 1, 2, 3, 4, 5]:
        _, py = map_pt(0, gy)
        d.line([(x0 * S, py), (x1 * S, py)], fill=GRID, width=S)
        d.text(((x0 - 8) * S, py), f"{gy}m", font=f_tick, fill=MUTED, anchor="rm")

    # Fill terrain polygon
    profile = data["profile"]
    poly = [map_pt(p[0], p[1]) for p in profile]
    poly_closed = poly + [map_pt(profile[-1][0], wy_min), map_pt(profile[0][0], wy_min)]
    d.polygon(poly_closed, fill=TERRAIN_FILL)
    d.line(poly, fill=TERRAIN_EDGE, width=2 * S)

    # Highlight 60-deg steep wall segment in coral
    steep_p0 = map_pt(profile[-2][0], profile[-2][1])
    steep_p1 = map_pt(profile[-1][0], profile[-1][1])
    d.line([steep_p0, steep_p1], fill=CORAL, width=3 * S)

    # Trajectories: without ground snap (amber dashed) and with ground snap (teal solid)
    nosnap_pts = [map_pt(p[0], p[1]) for p in data["nosnap_feet"]]
    snap_pts = [map_pt(p[0], p[1]) for p in data["snap_feet"]]

    draw_dashed_polyline(d, nosnap_pts[::2], AMBER, 2 * S, dash=9 * S, gap=6 * S)
    d.line(snap_pts, fill=TEAL, width=3 * S)

    # Capsule silhouettes at representative X positions along the grounded run
    target_xs = [1.4, 4.9, 9.2, 14.3, 18.4]
    snap_feet = data["snap_feet"]
    for idx, tx in enumerate(target_xs):
        best = min(snap_feet, key=lambda p: abs(p[0] - tx))
        col = CORAL if idx == len(target_xs) - 1 else BLUE
        draw_capsule_outline(d, map_pt, best[0], best[1], 0.35, 0.55, col, 2 * S)

    # Landmark callout annotations positioned in clean open sky/terrain space
    def callout(wx, wy, label, color, anchor="mb"):
        px, py = map_pt(wx, wy)
        lines = label.split("\n")
        line_h = 15 * S
        start_y = py - (len(lines) - 1) * line_h if anchor.endswith("b") else py
        for idx, line in enumerate(lines):
            d.text((px, start_y + idx * line_h), line, font=f_lbl, fill=color, anchor=anchor)

    callout(1.5, 2.25, "Flat floor", MUTED)
    callout(4.9, 3.25, "30 deg ramp (walkable)", TEAL)
    callout(9.3, 4.35, "3 stairs x 0.25 m\n(auto-step-up)", BLUE)
    callout(14.5, 4.05, "Crest + 25 deg downhill", TEXT)
    callout(14.8, 2.55, "No snap: floats airborne", AMBER, anchor="lm")
    callout(13.9, 1.35, "Ground snap: feet planted", TEAL, anchor="rm")
    callout(18.5, 4.15, "60 deg steep wall\n(blocked at x=18.4 m)", CORAL)

    # Legend box (top left inside panel)
    lx, ly = x0 + 14, y0 + 12
    d.rounded_rectangle([(lx * S, ly * S), ((lx + 320) * S, (ly + 72) * S)], radius=6 * S, fill=(16, 21, 29), outline=GRID, width=S)
    d.line([((lx + 10) * S, (ly + 16) * S), ((lx + 34) * S, (ly + 16) * S)], fill=TEAL, width=3 * S)
    d.text(((lx + 42) * S, (ly + 16) * S), "Feet path with ground snap (100% grounded)", font=f_tick, fill=TEXT, anchor="lm")
    draw_dashed_polyline(d, [((lx + 10) * S, (ly + 36) * S), ((lx + 34) * S, (ly + 36) * S)], AMBER, 2 * S, dash=6 * S, gap=4 * S)
    d.text(((lx + 42) * S, (ly + 36) * S), "Feet path without ground snap (airborne off crest)", font=f_tick, fill=TEXT, anchor="lm")
    d.line([((lx + 10) * S, (ly + 56) * S), ((lx + 34) * S, (ly + 56) * S)], fill=CORAL, width=3 * S)
    d.text(((lx + 42) * S, (ly + 56) * S), "Non-walkable 60 deg slope (> 45 deg limit)", font=f_tick, fill=TEXT, anchor="lm")

    d.text((((x0 + x1) / 2) * S, (y1 + 34) * S), "Horizontal Distance X (meters)", font=f_lbl, fill=AXIS, anchor="mt")
    d.text(((x0 - 40) * S, ((y0 + y1) / 2) * S), "Y (m)", font=f_lbl, fill=AXIS, anchor="mm")

    out_dir = os.path.join(HERE, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "controller3d.png")
    img.resize((W, H), Image.LANCZOS).save(out_path, optimize=True)
    print(f"Saved {out_path} ({os.path.getsize(out_path) / 1024:.1f} KB)")


if __name__ == "__main__":
    render()
