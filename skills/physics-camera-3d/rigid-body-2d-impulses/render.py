#!/usr/bin/env python3
"""Render media/impulses.png directly from the Swift simulation via --dump."""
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
        exe = os.path.join(td, "rigid_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(HERE, "RigidBody2D.swift"),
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


def draw_dashed_line(draw, x0, y0, x1, y1, color, width, dash=12, gap=8):
    dx, dy = x1 - x0, y1 - y0
    length = float(np.hypot(dx, dy))
    if length < 1e-6:
        return
    ux, uy = dx / length, dy / length
    pos = 0.0
    while pos < length:
        end = min(length, pos + dash)
        draw.line(
            [(x0 + ux * pos, y0 + uy * pos), (x0 + ux * end, y0 + uy * end)],
            fill=color,
            width=width,
        )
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

    img = Image.new("RGB", (W * S, H * S), BG)
    d = ImageDraw.Draw(img)

    f_title = load_font(20 * S)
    f_sub = load_font(14 * S)
    f_lbl = load_font(12 * S)
    f_tick = load_font(11 * S)

    d.text((28 * S, 16 * S), "2D Rigid-Body Sequential Impulse Solver: Restitution & Stack Stability", font=f_title, fill=TEXT)

    # Panel bounds
    p1 = (72, 74, 548, 412)
    p2 = (636, 74, 1126, 412)

    for (x0, y0, x1, y1), title in [
        (p1, "Bounce Height y(t) for e = 0.0, 0.50, 0.85"),
        (p2, "4-Box Stack Top Height Over 120 Steps (60 Hz)"),
    ]:
        d.rounded_rectangle([(x0 * S, y0 * S), (x1 * S, y1 * S)], radius=8 * S, fill=PANEL_BG, outline=GRID, width=S)
        d.text(((x0 + 6) * S, (y0 - 24) * S), title, font=f_sub, fill=TEXT)

    # --- Panel 1: Bounce trajectories ---
    x0, y0, x1, y1 = p1
    t_max, y_max = 2.5, 4.4

    def map1(t, y):
        px = x0 + (t / t_max) * (x1 - x0)
        py = y1 - (y / y_max) * (y1 - y0)
        return (px * S, py * S)

    for yt in [0, 1, 2, 3, 4]:
        _, py = map1(0, yt)
        d.line([(x0 * S, py), (x1 * S, py)], fill=GRID, width=S)
        d.text(((x0 - 8) * S, py), f"{yt}.0", font=f_tick, fill=MUTED, anchor="rm")
    for tt in [0.0, 0.5, 1.0, 1.5, 2.0, 2.5]:
        px, _ = map1(tt, 0)
        d.line([(px, y0 * S), (px, y1 * S)], fill=GRID, width=S)
        d.text((px, (y1 + 8) * S), f"{tt:.1f}s", font=f_tick, fill=MUTED, anchor="mt")

    # Floor radius line y = 0.3
    _, py_rest = map1(0, 0.3)
    draw_dashed_line(d, x0 * S, py_rest, x1 * S, py_rest, (100, 115, 135), S, dash=8 * S, gap=6 * S)
    d.text(((x0 + 8) * S, py_rest - 5 * S), "ball rest y = 0.30 m", font=f_tick, fill=MUTED, anchor="lb")

    series1 = [
        ("bounce_00", CORAL, "e = 0.00 (inelastic)"),
        ("bounce_50", AMBER, "e = 0.50"),
        ("bounce_85", BLUE, "e = 0.85"),
    ]
    for key, col, _ in series1:
        pts = [map1(t, y) for t, y in data[key]]
        d.line(pts, fill=col, width=2 * S)

    # Legend inside panel 1 (top right)
    lx, ly = x1 - 165, y0 + 14
    d.rounded_rectangle([(lx * S, ly * S), ((x1 - 10) * S, (ly + 66) * S)], radius=6 * S, fill=(16, 21, 29), outline=GRID, width=S)
    for idx, (_, col, label) in enumerate(series1):
        cy = (ly + 14 + idx * 19) * S
        d.line([((lx + 10) * S, cy), ((lx + 30) * S, cy)], fill=col, width=3 * S)
        d.text(((lx + 38) * S, cy), label, font=f_lbl, fill=TEXT, anchor="lm")

    d.text((((x0 + x1) / 2) * S, (y1 + 32) * S), "Time (seconds)", font=f_lbl, fill=AXIS, anchor="mt")
    d.text(((x0 - 44) * S, ((y0 + y1) / 2) * S), "y (m)", font=f_lbl, fill=AXIS, anchor="mm")

    # --- Panel 2: 4-Box Stack Stability ---
    x0, y0, x1, y1 = p2
    dt = data["stack_dt"]
    st_top = data["stack_stable_top"]
    nv_top = data["stack_naive_top"]
    st_pen = data["stack_stable_pen"]
    t_s_max = (len(st_top) - 1) * dt
    y_min2, y_max2 = 2.0, 4.3

    def map2(t, y):
        px = x0 + (t / t_s_max) * (x1 - x0)
        py = y1 - ((y - y_min2) / (y_max2 - y_min2)) * (y1 - y0)
        return (px * S, py * S)

    for yt in [2.0, 2.5, 3.0, 3.5, 4.0]:
        _, py = map2(0, yt)
        d.line([(x0 * S, py), (x1 * S, py)], fill=GRID, width=S)
        d.text(((x0 - 8) * S, py), f"{yt:.1f}", font=f_tick, fill=MUTED, anchor="rm")
    for tt in [0.0, 0.5, 1.0, 1.5, 2.0]:
        px, _ = map2(tt, y_min2)
        d.line([(px, y0 * S), (px, y1 * S)], fill=GRID, width=S)
        d.text((px, (y1 + 8) * S), f"{tt:.1f}s", font=f_tick, fill=MUTED, anchor="mt")

    # Nominal top height 4.0 m
    _, py_nom = map2(0, 4.0)
    draw_dashed_line(d, x0 * S, py_nom, x1 * S, py_nom, (150, 165, 185), S, dash=10 * S, gap=6 * S)
    d.text(((x0 + 10) * S, py_nom - 14 * S), "nominal height = 4.00 m", font=f_tick, fill=MUTED, anchor="lm")

    pts_stable = [map2(i * dt, y) for i, y in enumerate(st_top)]
    pts_naive = [map2(i * dt, max(y_min2, y)) for i, y in enumerate(nv_top)]
    d.line(pts_naive, fill=CORAL, width=2 * S)
    d.line(pts_stable, fill=TEAL, width=3 * S)

    # Annotation callouts
    final_st = st_top[-1]
    final_nv = nv_top[-1]
    max_pen = max(st_pen)
    d.text(
        ((x1 - 12) * S, map2(t_s_max, final_st)[1] + 18 * S),
        f"final {final_st:.3f} m (drift {(4.0 - final_st) / 4.0 * 100:.2f}%, max pen {max_pen * 1000:.1f} mm)",
        font=f_tick,
        fill=TEAL,
        anchor="rm",
    )
    nv_end = map2(t_s_max, max(y_min2, final_nv))
    nv_lbl = map2(t_s_max - 0.04, 3.00)
    r_dot = 3.5 * S
    d.ellipse([(nv_end[0] - r_dot, nv_end[1] - r_dot), (nv_end[0] + r_dot, nv_end[1] + r_dot)], fill=CORAL, outline=TEXT, width=S)
    draw_dashed_line(d, nv_lbl[0] - 8 * S, nv_lbl[1] + 10 * S, nv_end[0] - 2 * S, nv_end[1] - 6 * S, CORAL, S, dash=5 * S, gap=4 * S)
    d.text(
        (nv_lbl[0], nv_lbl[1]),
        f"naive sinks to {final_nv:.2f} m",
        font=f_tick,
        fill=CORAL,
        anchor="rm",
    )

    # Legend inside panel 2 (bottom left)
    lx, ly = x0 + 14, y1 - 66
    d.rounded_rectangle([(lx * S, ly * S), ((lx + 275) * S, (ly + 54) * S)], radius=6 * S, fill=(16, 21, 29), outline=GRID, width=S)
    d.line([((lx + 10) * S, (ly + 17) * S), ((lx + 32) * S, (ly + 17) * S)], fill=TEAL, width=3 * S)
    d.text(((lx + 40) * S, (ly + 17) * S), "14 iters + slop positional correction", font=f_lbl, fill=TEXT, anchor="lm")
    d.line([((lx + 10) * S, (ly + 37) * S), ((lx + 32) * S, (ly + 37) * S)], fill=CORAL, width=2 * S)
    d.text(((lx + 40) * S, (ly + 37) * S), "1 iter, no positional correction", font=f_lbl, fill=TEXT, anchor="lm")

    d.text((((x0 + x1) / 2) * S, (y1 + 32) * S), "Time (seconds)", font=f_lbl, fill=AXIS, anchor="mt")
    d.text(((x0 - 44) * S, ((y0 + y1) / 2) * S), "top y (m)", font=f_lbl, fill=AXIS, anchor="mm")

    out_dir = os.path.join(HERE, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "impulses.png")
    img.resize((W, H), Image.LANCZOS).save(out_path, optimize=True)
    print(f"Saved {out_path} ({os.path.getsize(out_path) / 1024:.1f} KB)")


if __name__ == "__main__":
    render()
