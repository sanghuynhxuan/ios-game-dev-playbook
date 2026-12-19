#!/usr/bin/env python3
"""Render media/camera3d.png directly from the Swift simulation via --dump."""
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
        exe = os.path.join(td, "cam3d_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(HERE, "Camera3DOrbit.swift"),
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


def draw_dashed_line(draw, x0, y0, x1, y1, color, width, dash=10, gap=7):
    dx, dy = x1 - x0, y1 - y0
    length = float(np.hypot(dx, dy))
    if length < 1e-6:
        return
    ux, uy = dx / length, dy / length
    pos = 0.0
    while pos < length:
        end = min(length, pos + dash)
        draw.line([(x0 + ux * pos, y0 + uy * pos), (x0 + ux * end, y0 + uy * end)], fill=color, width=width)
        pos += dash + gap


def draw_dashed_polyline(draw, pts, color, width, dash=10, gap=7):
    for i in range(len(pts) - 1):
        draw_dashed_line(draw, pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1], color, width, dash=dash, gap=gap)


def render():
    data = run_swift_dump()

    S = 2
    W, H = 1160, 480
    BG = (15, 19, 26)
    PANEL_BG = (22, 28, 38)
    GRID = (40, 50, 66)
    AXIS = (130, 145, 165)
    TEXT = (232, 238, 246)
    MUTED = (160, 174, 192)

    BLUE = (76, 166, 255)
    TEAL = (52, 211, 153)
    AMBER = (251, 191, 36)
    CORAL = (248, 113, 113)

    img = Image.new("RGB", (W * S, H * S), BG)
    d = ImageDraw.Draw(img)

    f_title = load_font(20 * S)
    f_sub = load_font(14 * S)
    f_lbl = load_font(12 * S)
    f_tick = load_font(11 * S)

    d.text((28 * S, 16 * S), "3D Third-Person Orbit Camera: Spring-Arm Occlusion & Half-Life Recovery", font=f_title, fill=TEXT)

    p1 = (68, 74, 608, 412)
    p2 = (668, 74, 1126, 412)

    for (x0, y0, x1, y1), title in [
        (p1, "Top-Down XZ Scene (Target, Wall Obstacle & Camera Boom)"),
        (p2, "Boom Length Over Time (Instant Pull-In, Half-Life = 0.25 s)"),
    ]:
        d.rounded_rectangle([(x0 * S, y0 * S), (x1 * S, y1 * S)], radius=8 * S, fill=PANEL_BG, outline=GRID, width=S)
        d.text(((x0 + 6) * S, (y0 - 24) * S), title, font=f_sub, fill=TEXT)

    # --- Panel 1: Top-down XZ map ---
    x0, y0, x1, y1 = p1
    wx_min, wx_max = -0.5, 19.5
    wz_min, wz_max = -1.2, 8.2

    def map1(wx, wz):
        px = x0 + ((wx - wx_min) / (wx_max - wx_min)) * (x1 - x0)
        py = y1 - ((wz - wz_min) / (wz_max - wz_min)) * (y1 - y0)
        return (px * S, py * S)

    for gx in [0, 4, 8, 12, 16]:
        px, _ = map1(gx, wz_min)
        d.line([(px, y0 * S), (px, y1 * S)], fill=GRID, width=S)
        d.text((px, (y1 + 8) * S), f"{gx}m", font=f_tick, fill=MUTED, anchor="mt")
    for gz in [0, 2, 4, 6]:
        _, py = map1(0, gz)
        d.line([(x0 * S, py), (x1 * S, py)], fill=GRID, width=S)
        d.text(((x0 - 8) * S, py), f"{gz}m", font=f_tick, fill=MUTED, anchor="rm")

    # Wall obstacle AABB
    w_x0, w_z0, w_x1, w_z1 = data["wall_xz"]
    tl = map1(w_x0, w_z1)
    br = map1(w_x1, w_z0)
    d.rectangle([tl, br], fill=(75, 36, 42), outline=CORAL, width=2 * S)
    d.text((((tl[0] + br[0]) * 0.5), ((tl[1] + br[1]) * 0.5)), "Wall AABB Obstacle", font=f_lbl, fill=(254, 202, 202), anchor="mm")

    # Paths
    target_pts = [map1(p[0], p[1]) for p in data["target_xz"]]
    pivot_pts = [map1(p[0], p[1]) for p in data["pivot_xz"]]
    ideal_pts = [map1(p[0], p[1]) for p in data["ideal_xz"]]
    actual_pts = [map1(p[0], p[1]) for p in data["actual_xz"]]

    # Draw spring-arm rays at sample timestamps
    n_pts = len(target_pts)
    for idx in [20, 80, 130, 175, 220, 275]:
        if idx < n_pts:
            p_piv = pivot_pts[idx]
            p_cam = actual_pts[idx]
            d.line([p_piv, p_cam], fill=(75, 95, 120), width=S)
            r = 3.5 * S
            d.ellipse([(p_cam[0] - r, p_cam[1] - r), (p_cam[0] + r, p_cam[1] + r)], fill=TEAL)

    draw_dashed_polyline(d, ideal_pts[::3], AMBER, 2 * S, dash=8 * S, gap=6 * S)
    d.line(target_pts, fill=BLUE, width=3 * S)
    d.line(actual_pts, fill=TEAL, width=3 * S)

    # Start & end target markers
    r = 4.5 * S
    d.ellipse([(target_pts[0][0] - r, target_pts[0][1] - r), (target_pts[0][0] + r, target_pts[0][1] + r)], fill=BLUE, outline=TEXT, width=S)
    d.ellipse([(target_pts[-1][0] - r, target_pts[-1][1] - r), (target_pts[-1][0] + r, target_pts[-1][1] + r)], fill=BLUE, outline=TEXT, width=S)
    d.text((target_pts[0][0] + 6 * S, target_pts[0][1] + 12 * S), "Target path (+X)", font=f_tick, fill=BLUE, anchor="lm")

    # Legend inside panel 1 (top right, cleanly above ideal boom line)
    lx, ly = x1 - 216, y0 + 8
    d.rounded_rectangle([(lx * S, ly * S), ((x1 - 8) * S, (ly + 66) * S)], radius=6 * S, fill=(16, 21, 29), outline=GRID, width=S)
    d.line([((lx + 10) * S, (ly + 14) * S), ((lx + 32) * S, (ly + 14) * S)], fill=BLUE, width=3 * S)
    d.text(((lx + 40) * S, (ly + 14) * S), "Target (+X at 3.5 m/s)", font=f_tick, fill=TEXT, anchor="lm")
    d.line([((lx + 10) * S, (ly + 33) * S), ((lx + 32) * S, (ly + 33) * S)], fill=TEAL, width=3 * S)
    d.text(((lx + 40) * S, (ly + 33) * S), "Actual camera path", font=f_tick, fill=TEXT, anchor="lm")
    draw_dashed_line(d, (lx + 10) * S, (ly + 52) * S, (lx + 32) * S, (ly + 52) * S, AMBER, 2 * S, dash=5 * S, gap=4 * S)
    d.text(((lx + 40) * S, (ly + 52) * S), "Unobstructed ideal boom", font=f_tick, fill=TEXT, anchor="lm")

    d.text((((x0 + x1) / 2) * S, (y1 + 32) * S), "World X (meters)", font=f_lbl, fill=AXIS, anchor="mt")
    d.text(((x0 - 40) * S, ((y0 + y1) / 2) * S), "Z (m)", font=f_lbl, fill=AXIS, anchor="mm")

    # --- Panel 2: Boom length over time ---
    x0, y0, x1, y1 = p2
    times = data["times"]
    booms = data["boom_len"]
    t_max = times[-1]
    b_min, b_max = 0.0, 6.8

    def map2(t, b):
        px = x0 + (t / t_max) * (x1 - x0)
        py = y1 - ((b - b_min) / (b_max - b_min)) * (y1 - y0)
        return (px * S, py * S)

    for bt in [0, 1, 2, 3, 4, 5, 6]:
        _, py = map2(0, bt)
        d.line([(x0 * S, py), (x1 * S, py)], fill=GRID, width=S)
        d.text(((x0 - 8) * S, py), f"{bt}.0", font=f_tick, fill=MUTED, anchor="rm")
    for tt in [0.0, 1.0, 2.0, 3.0, 4.0, 5.0]:
        px, _ = map2(tt, 0)
        d.line([(px, y0 * S), (px, y1 * S)], fill=GRID, width=S)
        d.text((px, (y1 + 8) * S), f"{tt:.1f}s", font=f_tick, fill=MUTED, anchor="mt")

    # Target boom dashed reference at 6.0 m
    _, py_tgt = map2(0, data["target_boom"])
    draw_dashed_line(d, x0 * S, py_tgt, x1 * S, py_tgt, AMBER, S, dash=8 * S, gap=6 * S)
    d.text(((x0 + 10) * S, py_tgt - 12 * S), "target boom = 6.00 m", font=f_tick, fill=AMBER, anchor="lm")

    # Find pull-in start and recovery start indices for callouts
    pull_idx = next((i for i, b in enumerate(booms) if b < 5.9), 0)
    # Recovery begins right after the last occluded frame (minimum boom plateau ends)
    min_b = min(booms)
    rec_idx = max(i for i, b in enumerate(booms) if b <= min_b + 0.05)

    # Shaded occluded zone
    ox0, _ = map2(times[pull_idx], 0)
    ox1, _ = map2(times[rec_idx], 0)
    d.rectangle([(ox0, y0 * S), (ox1, y1 * S)], fill=(48, 30, 36))
    d.text((((ox0 + ox1) * 0.5), (y0 + 16) * S), "occluded", font=f_tick, fill=CORAL, anchor="mm")

    # Plot boom curve
    boom_pts = [map2(t, b) for t, b in zip(times, booms)]
    d.line(boom_pts, fill=TEAL, width=3 * S)

    # Annotate instant pull-in and half-life recovery
    px_pull, py_pull = map2(times[pull_idx], booms[pull_idx])
    d.text((px_pull - 8 * S, (py_pull + py_tgt) * 0.5), "instant pull-in", font=f_tick, fill=CORAL, anchor="rm")

    # Half-life recovery marker (+0.25 s after rec_idx)
    t_hl = times[rec_idx] + data["half_life"]
    hl_idx = min(range(len(times)), key=lambda i: abs(times[i] - t_hl))
    px_hl, py_hl = map2(times[hl_idx], booms[hl_idx])
    r = 4.5 * S
    d.ellipse([(px_hl - r, py_hl - r), (px_hl + r, py_hl + r)], fill=AMBER, outline=TEXT, width=S)
    d.text((px_hl + 10 * S, py_hl - 6 * S), "+1 half-life (0.25 s)", font=f_tick, fill=AMBER, anchor="lm")
    d.text((px_hl + 10 * S, py_hl + 9 * S), f"boom = {booms[hl_idx]:.2f} m", font=f_tick, fill=AMBER, anchor="lm")

    d.text((((x0 + x1) / 2) * S, (y1 + 32) * S), "Time (seconds)", font=f_lbl, fill=AXIS, anchor="mt")
    d.text(((x0 - 42) * S, ((y0 + y1) / 2) * S), "boom (m)", font=f_lbl, fill=AXIS, anchor="mm")

    out_dir = os.path.join(HERE, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "camera3d.png")
    img.resize((W, H), Image.LANCZOS).save(out_path, optimize=True)
    print(f"Saved {out_path} ({os.path.getsize(out_path) / 1024:.1f} KB)")


if __name__ == "__main__":
    render()
