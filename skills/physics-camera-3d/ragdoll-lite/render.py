#!/usr/bin/env python3
"""Generates media/ragdoll.png from RagdollLite.swift + main.swift --dump."""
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
        exe = os.path.join(td, "ragdoll_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swifts, "-o", exe],
            check=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout)


def render():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = run_swift_dump(skill_dir)

    W, H = 1240, 440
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
    f_mono = load_font(12, mono=True)
    f_small = load_font(11, mono=True)

    draw.text((24, 14), "Verlet Ragdoll-Lite: Horizontal Impulse Collapse & Floor Settling", fill=TEXT, font=f_title)
    draw.text(
        (24, 42),
        "7-node stick figure (head, chest, pelvis, 2 hands, 2 feet), 12 Gauss-Seidel iterations, bend resistance & Coulomb floor friction",
        fill=MUTED,
        font=f_sub,
    )

    snaps = data["snapshots"]
    edges = data["edges"]
    n = len(snaps)

    margin_x = 24
    gap = 14
    panel_w = (W - 2 * margin_x - (n - 1) * gap) // n
    panel_y0 = 76
    panel_y1 = H - 24

    # Common world bounds across all 5 panels (extra left padding keeps Panel 1 hand clear of y-axis labels)
    x_min, x_max = -1.25, 2.25
    y_min, y_max = -0.18, 2.35

    for idx, snap in enumerate(snaps):
        px0 = margin_x + idx * (panel_w + gap)
        px1 = px0 + panel_w
        draw.rounded_rectangle((px0, panel_y0, px1, panel_y1), radius=8, fill=PANEL_BG, outline=BORDER, width=1)

        # Top badge
        t_val = snap["t"]
        ke_val = snap["ke"]
        err_val = snap["maxBoneErrPct"]
        draw.text((px0 + 12, panel_y0 + 10), f"t = {t_val:.2f} s", fill=CYAN if idx == 0 else TEXT, font=f_sub)
        draw.text((px0 + 12, panel_y0 + 29), f"KE={ke_val:5.1f} J  err={err_val:.2f}%", fill=MUTED, font=f_small)

        # Plot region
        gx0, gy0, gx1, gy1 = px0 + 12, panel_y0 + 52, px1 - 12, panel_y1 - 22
        draw.rectangle((gx0, gy0, gx1, gy1), fill=(15, 20, 31), outline=(40, 50, 72), width=1)

        def to_px(wx, wy):
            u = (wx - x_min) / (x_max - x_min)
            v = 1.0 - (wy - y_min) / (y_max - y_min)
            return gx0 + u * (gx1 - gx0), gy0 + v * (gy1 - gy0)

        # Height reference lines (0.5m, 1.0m, 1.5m)
        for hy in (0.5, 1.0, 1.5, 2.0):
            _, sy = to_px(0, hy)
            draw.line((gx0 + 1, sy, gx1 - 1, sy), fill=(27, 35, 52), width=1)
            if idx == 0:
                draw.text((gx0 + 4, sy - 13), f"{hy:.1f}m", fill=(95, 110, 138), font=f_small)

        # Vertical x=0 reference line
        sx0, _ = to_px(0.0, 0.0)
        draw.line((sx0, gy0 + 1, sx0, gy1 - 1), fill=(34, 44, 66), width=1)

        # Floor y = 0
        _, fy = to_px(0.0, 0.0)
        draw.rectangle((gx0 + 1, fy, gx1 - 1, gy1 - 1), fill=(26, 33, 46))
        draw.line((gx0 + 1, fy, gx1 - 1, fy), fill=GREEN, width=2)

        # Head motion trail
        trail = snap["trail"]
        if len(trail) > 1:
            t_pts = [to_px(pt[0], pt[1]) for pt in trail]
            draw.line(t_pts, fill=(92, 74, 44), width=2)

        pts = snap["particles"]
        coords = [to_px(p["x"], p["y"]) for p in pts]

        # Draw bones
        for e_idx, (a, b) in enumerate(edges):
            col = CYAN if e_idx < 2 else (AMBER if e_idx < 4 else (140, 180, 245))
            draw.line((coords[a], coords[b]), fill=col, width=4)

        # Draw joints + larger head circle
        for j_idx, p in enumerate(pts):
            cx, cy = coords[j_idx]
            if j_idx == 0:
                r_px = 11
                draw.ellipse((cx - r_px, cy - r_px, cx + r_px, cy + r_px), fill=(34, 62, 86), outline=CYAN, width=3)
            else:
                r_px = 4
                jcol = TEXT if j_idx in (1, 2) else (190, 210, 235)
                draw.ellipse((cx - r_px, cy - r_px, cx + r_px, cy + r_px), fill=jcol, outline=(15, 20, 30), width=1)

        # Impact arrow on first panel (label lifted well clear above head circle)
        if idx == 0:
            hx, hy = coords[0]
            ax0 = hx - 44
            ax1 = hx - 16
            draw.line((ax0, hy, ax1, hy), fill=CORAL, width=3)
            draw.polygon([(ax1 + 4, hy), (ax1 - 6, hy - 6), (ax1 - 6, hy + 6)], fill=CORAL)
            draw.text((hx - 22, hy - 34), "Hit +7.2 m/s", fill=CORAL, font=f_small)

        # Bottom caption inside panel
        captions = ["Impact start", "Whiplash tilt", "Mid-fall", "Floor bounce", "Settled rest"]
        draw.text((px0 + 12, panel_y1 - 18), captions[idx], fill=MUTED, font=f_small)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "ragdoll.png")
    img.save(out_path, format="PNG", optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    render()
