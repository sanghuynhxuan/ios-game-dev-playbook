#!/usr/bin/env python3
"""Generates media/blend-tree.png from AnimationBlendTree.swift + main.swift --dump."""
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
        exe = os.path.join(td, "blend_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swifts, "-o", exe],
            check=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout)


def draw_dashed_polyline(draw, pts, color, width=2, dash=7, gap=5):
    for i in range(len(pts) - 1):
        x0, y0 = pts[i]
        x1, y1 = pts[i + 1]
        dx, dy = x1 - x0, y1 - y0
        dist = float(np.hypot(dx, dy))
        if dist < 1e-4:
            continue
        ux, uy = dx / dist, dy / dist
        pos = 0.0
        while pos < dist:
            end = min(pos + dash, dist)
            draw.line((x0 + ux * pos, y0 + uy * pos, x0 + ux * end, y0 + uy * end), fill=color, width=width)
            pos += dash + gap


def draw_diamond(draw, pt, r, fill, outline):
    x, y = pt
    poly = [(x, y - r), (x + r, y), (x, y + r), (x - r, y)]
    draw.polygon(poly, fill=fill, outline=outline)


def render():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = run_swift_dump(skill_dir)

    W, H = 1240, 520
    BG = (15, 20, 30)
    PANEL_BG = (22, 29, 43)
    PLOT_BG = (15, 20, 31)
    BORDER = (52, 65, 90)
    GRID = (30, 39, 58)
    TEXT = (232, 238, 248)
    MUTED = (148, 163, 184)
    CYAN = (56, 204, 242)
    AMBER = (248, 180, 58)
    CORAL = (245, 102, 128)
    GREEN = (74, 222, 128)
    VIOLET = (167, 139, 250)

    img = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(img, "RGBA")

    f_title = load_font(22)
    f_sub = load_font(14)
    f_head = load_font(15)
    f_small = load_font(11, mono=True)

    draw.text((24, 14), "Animation State Machine & Phase-Synchronized Blend Tree", fill=TEXT, font=f_title)
    draw.text(
        (24, 42),
        "1D Idle/Walk/Run blend weights with synced cadence frequency and wrap-safe normalized footstep event rail",
        fill=MUTED,
        font=f_sub,
    )

    margin_x = 24
    gap = 20
    panel_w = (W - 2 * margin_x - gap) // 2
    py0, py1 = 76, H - 22

    # --- Panel 1 (Left): 1D Blend Weights & Synced Frequency vs Speed ---
    p1x0, p1x1 = margin_x, margin_x + panel_w
    draw.rounded_rectangle((p1x0, py0, p1x1, py1), radius=8, fill=PANEL_BG, outline=BORDER, width=1)
    draw.text((p1x0 + 16, py0 + 12), "1. 1D Blend Tree Weights & Synced Cycle Frequency", fill=TEXT, font=f_head)
    draw.text((p1x0 + 16, py0 + 34), "Thresholds: Idle 0.0 (1.40s), Walk 2.0 (0.90s), Run 6.0 m/s (0.58s)", fill=MUTED, font=f_small)

    gx0, gy0, gx1, gy1 = p1x0 + 46, py0 + 58, p1x1 - 50, py1 - 44
    draw.rectangle((gx0, gy0, gx1, gy1), fill=PLOT_BG, outline=(40, 50, 72), width=1)

    spd_max = 7.5
    freq_max = 2.0

    def to_px_w(spd, w):
        u = spd / spd_max
        v = 1.0 - w / 1.24
        return gx0 + u * (gx1 - gx0), gy0 + v * (gy1 - gy0)

    def to_px_f(spd, hz):
        u = spd / spd_max
        v = 1.0 - hz / 2.20
        return gx0 + u * (gx1 - gx0), gy0 + v * (gy1 - gy0)

    # Grid & axes
    for xv in (0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0):
        sx, _ = to_px_w(xv, 0)
        draw.line((sx, gy0 + 1, sx, gy1 - 1), fill=GRID, width=1)
        draw.text((sx - 10, gy1 + 6), f"{xv:.0f}", fill=MUTED, font=f_small)
    for wv in (0.0, 0.25, 0.50, 0.75, 1.0):
        _, sy = to_px_w(0, wv)
        draw.line((gx0 + 1, sy, gx1 - 1, sy), fill=GRID, width=1)
        draw.text((p1x0 + 10, sy - 6), f"{wv:.2f}", fill=MUTED, font=f_small)
    # Right axis labels (Frequency Hz)
    for hz in (0.5, 1.0, 1.5, 2.0):
        _, sy = to_px_f(0, hz)
        draw.text((gx1 + 6, sy - 6), f"{hz:.1f}Hz", fill=AMBER, font=f_small)

    draw.text((gx0 + (gx1 - gx0) // 2 - 44, py1 - 18), "Speed (m/s)", fill=MUTED, font=f_small)

    sc = data["speedCurve"]
    pts_idle = [to_px_w(p["speed"], p["wIdle"]) for p in sc]
    pts_walk = [to_px_w(p["speed"], p["wWalk"]) for p in sc]
    pts_run  = [to_px_w(p["speed"], p["wRun"])  for p in sc]
    pts_freq = [to_px_f(p["speed"], p["freqHz"]) for p in sc]

    draw.line(pts_idle, fill=(148, 163, 184), width=3)
    draw.line(pts_walk, fill=CYAN, width=3)
    draw.line(pts_run,  fill=CORAL, width=3)
    draw_dashed_polyline(draw, pts_freq, AMBER, width=2, dash=7, gap=5)

    # Legend inside panel 1 (tight top-right bar clear of curves)
    lx1, ly1 = gx1 - 282, gy0 + 8
    draw.rounded_rectangle((lx1, ly1, gx1 - 8, ly1 + 30), radius=6, fill=(18, 25, 38, 232), outline=BORDER, width=1)
    items1 = [((148, 163, 184), "Idle"), (CYAN, "Walk"), (CORAL, "Run"), (AMBER, "Freq(Hz)")]
    cx = lx1 + 10
    for col, lbl in items1:
        draw.line((cx, ly1 + 15, cx + 13, ly1 + 15), fill=col, width=3)
        draw.text((cx + 17, ly1 + 9), lbl, fill=col, font=f_small)
        cx += 22 + len(lbl) * 7 + 8

    # --- Panel 2 (Right): Normalized Phase & Footstep Events Across Walk -> Run Ramp ---
    p2x0, p2x1 = p1x1 + gap, p1x1 + gap + panel_w
    draw.rounded_rectangle((p2x0, py0, p2x1, py1), radius=8, fill=PANEL_BG, outline=BORDER, width=1)
    draw.text((p2x0 + 16, py0 + 12), "2. Synced Phase & Footstep Rail (Walk -> Run Ramp)", fill=TEXT, font=f_head)
    draw.text((p2x0 + 16, py0 + 34), "Footstep_L (0.25) & Footstep_R (0.75) accelerate cleanly with zero drift", fill=MUTED, font=f_small)

    hx0, hy0, hx1, hy1 = p2x0 + 46, py0 + 58, p2x1 - 18, py1 - 44
    draw.rectangle((hx0, hy0, hx1, hy1), fill=PLOT_BG, outline=(40, 50, 72), width=1)

    t_max = 3.0

    def to_px2(t, ph):
        u = t / t_max
        v = 1.0 - ph / 1.30
        return hx0 + u * (hx1 - hx0), hy0 + v * (hy1 - hy0)

    # Shaded Walk->Run ramp band [0.8s .. 2.0s] (starts cleanly below top legend header)
    _, top_phase_y = to_px2(0, 1.0)
    rx0, _ = to_px2(0.8, 0)
    rx1, _ = to_px2(2.0, 0)
    draw.rectangle((rx0, top_phase_y, rx1, hy1 - 1), fill=(56, 204, 242, 22))

    # Dedicated top legend bar completely above phase = 1.0 (zero sawtooth overlap)
    lx2, ly2 = hx0 + 10, hy0 + 6
    draw.rounded_rectangle((lx2, ly2, hx1 - 10, ly2 + 28), radius=6, fill=(18, 25, 38, 232), outline=BORDER, width=1)
    draw_diamond(draw, (lx2 + 18, ly2 + 14), 5, fill=GREEN, outline=PLOT_BG)
    draw.text((lx2 + 29, ly2 + 8), "Footstep_L (phase 0.25)", fill=GREEN, font=f_small)
    draw_diamond(draw, (lx2 + 218, ly2 + 14), 5, fill=CORAL, outline=PLOT_BG)
    draw.text((lx2 + 229, ly2 + 8), "Footstep_R (phase 0.75)", fill=CORAL, font=f_small)
    draw.line((lx2 + 412, ly2 + 14, lx2 + 430, ly2 + 14), fill=CYAN, width=2)
    draw.text((lx2 + 436, ly2 + 8), "Phase", fill=CYAN, font=f_small)

    # Region labels cleanly tucked between legend bar and phase = 1.0 line
    reg_y = ly2 + 36
    draw.text((hx0 + 8, reg_y), "Walk 2m/s", fill=MUTED, font=f_small)
    draw.text((rx0 + 10, reg_y), "Walk -> Run Ramp (2 -> 6 m/s)", fill=(125, 211, 252), font=f_small)
    draw.text((rx1 + 10, reg_y), "Run 6m/s", fill=MUTED, font=f_small)

    # Grid & axes
    for tv in (0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0):
        sx, _ = to_px2(tv, 0)
        draw.line((sx, hy0 + 1, sx, hy1 - 1), fill=GRID, width=1)
        draw.text((sx - 10, hy1 + 6), f"{tv:.1f}", fill=MUTED, font=f_small)
    for ph in (0.0, 0.25, 0.50, 0.75, 1.0):
        _, sy = to_px2(0, ph)
        col_g = (52, 65, 92) if ph in (0.25, 0.75) else GRID
        draw.line((hx0 + 1, sy, hx1 - 1, sy), fill=col_g, width=1)
        draw.text((p2x0 + 10, sy - 6), f"{ph:.2f}", fill=MUTED, font=f_small)

    draw.text((hx0 + (hx1 - hx0) // 2 - 36, py1 - 18), "Time (s)", fill=MUTED, font=f_small)

    # Draw phase sawtooth segments (break line on loop wrap-around where phase drops)
    tl = data["timeline"]
    seg = []
    prev_ph = -1.0
    for pt in tl:
        ph = pt["phase"]
        if ph < prev_ph - 0.5:
            if len(seg) >= 2:
                draw.line(seg, fill=CYAN, width=2)
            seg = []
        seg.append(to_px2(pt["t"], ph))
        prev_ph = ph
    if len(seg) >= 2:
        draw.line(seg, fill=CYAN, width=2)

    # Plot fired footstep events
    for ev in data["firedEvents"]:
        pt = to_px2(ev["t"], ev["phase"])
        is_left = ev["name"] == "Footstep_L"
        col = GREEN if is_left else CORAL
        draw_diamond(draw, pt, 6, fill=col, outline=PLOT_BG)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "blend-tree.png")
    img.save(out_path, optimize=True)
    sz_kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({sz_kb:.1f} KB)")


if __name__ == "__main__":
    render()
