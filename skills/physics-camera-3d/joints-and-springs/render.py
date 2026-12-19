#!/usr/bin/env python3
"""Render media/springs.png directly from the Swift simulation via --dump."""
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
        exe = os.path.join(td, "springs_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(HERE, "JointsAndSprings.swift"),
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


def render():
    data = run_swift_dump()

    S = 2
    W, H = 1160, 480
    BG = (15, 19, 26)
    PANEL_BG = (22, 28, 38)
    GRID = (42, 52, 68)
    AXIS = (130, 145, 165)
    TEXT = (232, 238, 246)
    MUTED = (160, 174, 192)

    BLUE = (76, 166, 255)
    TEAL = (52, 211, 153)
    AMBER = (251, 191, 36)
    CORAL = (248, 113, 113)
    VIOLET = (167, 139, 250)

    img = Image.new("RGB", (W * S, H * S), BG)
    d = ImageDraw.Draw(img)

    f_title = load_font(20 * S)
    f_sub = load_font(14 * S)
    f_lbl = load_font(12 * S)
    f_tick = load_font(11 * S)

    d.text((28 * S, 16 * S), "Springs, Damping Ratios & XPBD Multi-Link Constraint Chain", font=f_title, fill=TEXT)

    p1 = (72, 74, 574, 412)
    p2 = (636, 74, 1126, 412)

    for (x0, y0, x1, y1), title in [
        (p1, "Damped Harmonic Oscillator (omega0 = 6 rad/s, x0 = 1.0)"),
        (p2, "6-Link Chain Under Gravity (XPBD Distance + +-35 deg Hinge)"),
    ]:
        d.rounded_rectangle([(x0 * S, y0 * S), (x1 * S, y1 * S)], radius=8 * S, fill=PANEL_BG, outline=GRID, width=S)
        d.text(((x0 + 6) * S, (y0 - 24) * S), title, font=f_sub, fill=TEXT)

    # --- Panel 1: Spring response curves ---
    x0, y0, x1, y1 = p1
    times = data["times"]
    t_max = times[-1]
    y_min1, y_max1 = -0.65, 1.15

    def map1(t, y):
        px = x0 + (t / t_max) * (x1 - x0)
        py = y1 - ((y - y_min1) / (y_max1 - y_min1)) * (y1 - y0)
        return (px * S, py * S)

    for yt in [-0.5, 0.0, 0.5, 1.0]:
        _, py = map1(0, yt)
        col = (85, 100, 120) if abs(yt) < 1e-6 else GRID
        d.line([(x0 * S, py), (x1 * S, py)], fill=col, width=S)
        d.text(((x0 - 8) * S, py), f"{yt:+.1f}" if yt != 0 else "0.0", font=f_tick, fill=MUTED, anchor="rm")
    for tt in [0.0, 0.5, 1.0, 1.5, 2.0, 2.5]:
        px, _ = map1(tt, y_min1)
        d.line([(px, y0 * S), (px, y1 * S)], fill=GRID, width=S)
        d.text((px, (y1 + 8) * S), f"{tt:.1f}s", font=f_tick, fill=MUTED, anchor="mt")

    # 2% settling band
    _, py_hi = map1(0, 0.02)
    _, py_lo = map1(0, -0.02)
    d.rectangle([(x0 * S, py_hi), (x1 * S, py_lo)], fill=(32, 48, 52))

    # Plot simulated solid lines + analytical dots every 12 samples
    curves = [
        ("under_sim", "under_exact", BLUE, "zeta = 0.2 (underdamped)"),
        ("crit_sim", "crit_exact", TEAL, "zeta = 1.0 (critical)"),
        ("over_sim", "over_exact", AMBER, "zeta = 2.0 (overdamped)"),
    ]
    for k_sim, k_ex, col, _ in curves:
        pts = [map1(t, y) for t, y in zip(times, data[k_sim])]
        d.line(pts, fill=col, width=2 * S)
        for i in range(0, len(times), 16):
            ex, ey = map1(times[i], data[k_ex][i])
            r = 2.5 * S
            d.ellipse([(ex - r, ey - r), (ex + r, ey + r)], outline=(240, 245, 255), width=S)

    # Legend (top right of panel 1)
    lx, ly = x1 - 210, y0 + 14
    d.rounded_rectangle([(lx * S, ly * S), ((x1 - 10) * S, (ly + 84) * S)], radius=6 * S, fill=(16, 21, 29), outline=GRID, width=S)
    for idx, (_, _, col, label) in enumerate(curves):
        cy = (ly + 14 + idx * 19) * S
        d.line([((lx + 10) * S, cy), ((lx + 30) * S, cy)], fill=col, width=3 * S)
        d.text(((lx + 38) * S, cy), label, font=f_lbl, fill=TEXT, anchor="lm")
    cy = (ly + 14 + 3 * 19) * S
    d.ellipse([((lx + 16) * S, cy - 3 * S), ((lx + 24) * S, cy + 3 * S)], outline=(240, 245, 255), width=S)
    d.text(((lx + 38) * S, cy), "exact analytical", font=f_lbl, fill=MUTED, anchor="lm")

    d.text((((x0 + x1) / 2) * S, (y1 + 32) * S), "Time (seconds)", font=f_lbl, fill=AXIS, anchor="mt")
    d.text(((x0 - 46) * S, ((y0 + y1) / 2) * S), "x(t)", font=f_lbl, fill=AXIS, anchor="mm")

    # --- Panel 2: Multi-link chain snapshots ---
    x0, y0, x1, y1 = p2
    # Equal aspect ratio world mapping with generous left margin for full swing + labels
    wx_min, wx_max = -2.95, 3.25
    wy_min, wy_max = -3.15, 0.55
    pw = x1 - x0
    ph = y1 - y0
    scale = min(pw / (wx_max - wx_min), ph / (wy_max - wy_min))
    cx_off = x0 + (pw - scale * (wx_max - wx_min)) * 0.5
    cy_off = y0 + (ph - scale * (wy_max - wy_min)) * 0.5

    def map2(wx, wy):
        px = cx_off + (wx - wx_min) * scale
        py = cy_off + (wy_max - wy) * scale
        return (px * S, py * S)

    # Grid lines
    for gx in [-2, -1, 0, 1, 2, 3]:
        px, _ = map2(gx, 0)
        if x0 * S <= px <= x1 * S:
            d.line([(px, y0 * S), (px, y1 * S)], fill=GRID, width=S)
            d.text((px, (y1 + 8) * S), f"{gx}m", font=f_tick, fill=MUTED, anchor="mt")
    for gy in [-3, -2, -1, 0]:
        _, py = map2(0, gy)
        if y0 * S <= py <= y1 * S:
            d.line([(x0 * S, py), (x1 * S, py)], fill=GRID, width=S)
            d.text(((x0 - 8) * S, py), f"{gy}m", font=f_tick, fill=MUTED, anchor="rm")

    # Tip trajectory
    trail = [map2(pt[0], pt[1]) for pt in data["tip_trail"]]
    for i in range(0, len(trail) - 1, 2):
        d.line([trail[i], trail[i + 1]], fill=(95, 110, 140), width=S)

    # Chain snapshots colored from faded to bright
    snaps = data["chain_snapshots"]
    palette = [
        (100, 116, 139),
        (96, 165, 250),
        (56, 189, 248),
        (52, 211, 153),
        (251, 191, 36),
        (248, 113, 113),
    ]
    for idx, snap in enumerate(snaps):
        col = palette[idx % len(palette)]
        pts = [map2(pt[0], pt[1]) for pt in snap["pts"]]
        d.line(pts, fill=col, width=(3 if idx == len(snaps) - 1 else 2) * S)
        for j, (px, py) in enumerate(pts):
            r = (4.5 if j == 0 else 3.0) * S
            fill = (255, 255, 255) if j == 0 else col
            d.ellipse([(px - r, py - r), (px + r, py + r)], fill=fill, outline=(15, 19, 26), width=S)
        # Label timestamp near tip without touching panel borders
        tx, ty = pts[-1]
        if idx == 0:
            d.text((tx, ty - 12 * S), f"t={snap['t']:.2f}s", font=f_tick, fill=col, anchor="mb")
        elif idx == len(snaps) - 1:
            d.text((tx + 6 * S, ty + 14 * S), f"t={snap['t']:.2f}s", font=f_tick, fill=col, anchor="lt")
        elif snap["pts"][-1][0] >= 0:
            d.text((tx + 10 * S, ty + 6 * S), f"t={snap['t']:.2f}s", font=f_tick, fill=col, anchor="lm")
        else:
            d.text((tx - 10 * S, ty + 6 * S), f"t={snap['t']:.2f}s", font=f_tick, fill=col, anchor="rm")

    # Pin label
    ax, ay = map2(0, 0)
    d.text((ax, ay - 14 * S), "pinned anchor (0, 0)", font=f_tick, fill=TEXT, anchor="mb")

    # Small info box (bottom left of panel 2)
    lx, ly = x0 + 12, y1 - 44
    d.rounded_rectangle([(lx * S, ly * S), ((lx + 210) * S, (ly + 32) * S)], radius=6 * S, fill=(16, 21, 29), outline=GRID, width=S)
    d.text(((lx + 10) * S, (ly + 16) * S), "6 links x 0.45 m, 8 iters x 4 sub", font=f_tick, fill=MUTED, anchor="lm")

    d.text((((x0 + x1) / 2) * S, (y1 + 32) * S), "World X (meters)", font=f_lbl, fill=AXIS, anchor="mt")
    d.text(((x0 - 38) * S, ((y0 + y1) / 2) * S), "Y (m)", font=f_lbl, fill=AXIS, anchor="mm")

    out_dir = os.path.join(HERE, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "springs.png")
    img.resize((W, H), Image.LANCZOS).save(out_path, optimize=True)
    print(f"Saved {out_path} ({os.path.getsize(out_path) / 1024:.1f} KB)")


if __name__ == "__main__":
    render()
