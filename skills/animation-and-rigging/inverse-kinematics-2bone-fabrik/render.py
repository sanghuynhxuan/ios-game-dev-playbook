#!/usr/bin/env python3
"""Generates media/ik-solvers.png from InverseKinematics.swift + main.swift --dump."""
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
        exe = os.path.join(td, "ik_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swifts, "-o", exe],
            check=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout)


def draw_dashed_line(draw, p0, p1, color, width=2, dash=7, gap=5):
    x0, y0 = p0
    x1, y1 = p1
    dx, dy = x1 - x0, y1 - y0
    dist = float(np.hypot(dx, dy))
    if dist < 1e-4:
        return
    ux, uy = dx / dist, dy / dist
    pos = 0.0
    while pos < dist:
        end = min(pos + dash, dist)
        draw.line((x0 + ux * pos, y0 + uy * pos, x0 + ux * end, y0 + uy * end), fill=color, width=width)
        pos += dash + gap


def draw_cross_marker(draw, pt, r, color, width=2):
    x, y = pt
    draw.line((x - r, y - r, x + r, y + r), fill=color, width=width)
    draw.line((x - r, y + r, x + r, y - r), fill=color, width=width)
    draw.ellipse((x - r - 2, y - r - 2, x + r + 2, y + r + 2), outline=color, width=1)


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

    draw.text((24, 14), "Inverse Kinematics: Analytic 2-Bone IK & Multi-Joint FABRIK", fill=TEXT, font=f_title)
    draw.text(
        (24, 42),
        "Left: law-of-cosines leg IK with pole vector & 0.999 stretch clamp | Right: 5-bone FABRIK convergence",
        fill=MUTED,
        font=f_sub,
    )

    margin_x = 24
    gap = 20
    panel_w = (W - 2 * margin_x - gap) // 2
    py0, py1 = 76, H - 22

    # --- Panel 1 (Left): 2-Bone Leg IK on Sloped Ground ---
    p1x0, p1x1 = margin_x, margin_x + panel_w
    draw.rounded_rectangle((p1x0, py0, p1x1, py1), radius=8, fill=PANEL_BG, outline=BORDER, width=1)
    draw.text((p1x0 + 16, py0 + 12), "1. Analytic 2-Bone Leg IK (Pole Vector & Reach Clamp)", fill=TEXT, font=f_head)
    draw.text((p1x0 + 16, py0 + 34), "L1 = 0.55 m, L2 = 0.52 m, pole forward (+X), max reach = 0.999*(L1+L2)", fill=MUTED, font=f_small)

    gx0, gy0, gx1, gy1 = p1x0 + 46, py0 + 58, p1x1 - 18, py1 - 40
    draw.rectangle((gx0, gy0, gx1, gy1), fill=PLOT_BG, outline=(40, 50, 72), width=1)

    x1_min, x1_max = -0.55, 2.35
    y1_min, y1_max = -0.10, 1.50

    def to_px1(wx, wy):
        u = (wx - x1_min) / (x1_max - x1_min)
        v = 1.0 - (wy - y1_min) / (y1_max - y1_min)
        return gx0 + u * (gx1 - gx0), gy0 + v * (gy1 - gy0)

    for xv in (-0.5, 0.0, 0.5, 1.0, 1.5, 2.0):
        sx, _ = to_px1(xv, 0)
        draw.line((sx, gy0 + 1, sx, gy1 - 1), fill=GRID, width=1)
        draw.text((sx - 12, gy1 + 6), f"{xv:.1f}", fill=MUTED, font=f_small)
    for yv in (0.0, 0.5, 1.0, 1.5):
        _, sy = to_px1(0, yv)
        draw.line((gx0 + 1, sy, gx1 - 1, sy), fill=GRID, width=1)
        draw.text((p1x0 + 10, sy - 6), f"{yv:4.1f}", fill=MUTED, font=f_small)
    draw.text((gx0 + (gx1 - gx0) // 2 - 42, py1 - 18), "World X (m)", fill=MUTED, font=f_small)

    # Sloped terrain profile polygon
    terrain_pts = [
        to_px1(-0.55, 0.05),
        to_px1(0.05, 0.05),
        to_px1(0.95, 0.42),
        to_px1(1.30, 0.42),
        to_px1(1.65, 0.10),
        to_px1(2.35, 0.10),
        to_px1(2.35, -0.10),
        to_px1(-0.55, -0.10),
    ]
    draw.polygon(terrain_pts, fill=(38, 52, 74, 150))
    draw.line(terrain_pts[:6], fill=(100, 128, 168), width=2)

    leg_colors = [CYAN, GREEN, CORAL]
    for idx, leg in enumerate(data["legs"]):
        col = leg_colors[idx]
        r_pt = to_px1(*leg["root"])
        m_pt = to_px1(*leg["mid"])
        e_pt = to_px1(*leg["end"])
        t_pt = to_px1(*leg["target"])
        p_pt = to_px1(*leg["pole"])

        # Pole reference ray (subtle dashed)
        draw_dashed_line(draw, m_pt, p_pt, (248, 180, 58, 120), width=1, dash=4, gap=4)
        draw.rectangle((p_pt[0] - 3, p_pt[1] - 3, p_pt[0] + 3, p_pt[1] + 3), fill=AMBER)

        # If unreachable, show gap from clamped end to target
        if not leg["reached"]:
            draw_dashed_line(draw, e_pt, t_pt, (245, 102, 128, 180), width=2, dash=4, gap=4)

        draw.line((r_pt[0], r_pt[1], m_pt[0], m_pt[1]), fill=col, width=4)
        draw.line((m_pt[0], m_pt[1], e_pt[0], e_pt[1]), fill=col, width=4)
        for pt, rad in ((r_pt, 5), (m_pt, 5), (e_pt, 4)):
            draw.ellipse((pt[0] - rad, pt[1] - rad, pt[0] + rad, pt[1] + rad), fill=col, outline=PLOT_BG, width=1)
        draw_cross_marker(draw, t_pt, 5, AMBER if leg["reached"] else CORAL, width=2)

        # Case label above hip
        ang = leg["angleDeg"]
        tag = f"{leg['label']}"
        sub = f"knee {ang:.0f} deg" if leg["reached"] else "clamped 0.999"
        draw.text((r_pt[0] - 34, r_pt[1] - 34), tag, fill=col, font=f_small)
        draw.text((r_pt[0] - 34, r_pt[1] - 20), sub, fill=MUTED, font=f_small)

    # Legend inside panel 1 (top-left)
    lx1, ly1 = gx0 + 10, gy0 + 10
    draw.rounded_rectangle((lx1, ly1, lx1 + 190, ly1 + 54), radius=6, fill=(18, 25, 38, 225), outline=BORDER, width=1)
    draw.rectangle((lx1 + 12, ly1 + 13, lx1 + 18, ly1 + 19), fill=AMBER)
    draw.text((lx1 + 28, ly1 + 10), "Pole target (+X knee)", fill=AMBER, font=f_small)
    draw_cross_marker(draw, (lx1 + 15, ly1 + 36), 4, AMBER, width=2)
    draw.text((lx1 + 28, ly1 + 30), "Foot IK target", fill=TEXT, font=f_small)

    # --- Panel 2 (Right): 5-Bone FABRIK Convergence ---
    p2x0, p2x1 = p1x1 + gap, p1x1 + gap + panel_w
    draw.rounded_rectangle((p2x0, py0, p2x1, py1), radius=8, fill=PANEL_BG, outline=BORDER, width=1)
    draw.text((p2x0 + 16, py0 + 12), "2. 5-Bone FABRIK Chain Convergence (Iterations 0..8)", fill=TEXT, font=f_head)
    draw.text((p2x0 + 16, py0 + 34), "Root pinned at (0, 0); forward + backward passes preserve segment lengths", fill=MUTED, font=f_small)

    hx0, hy0, hx1, hy1 = p2x0 + 46, py0 + 58, p2x1 - 18, py1 - 40
    draw.rectangle((hx0, hy0, hx1, hy1), fill=PLOT_BG, outline=(40, 50, 72), width=1)

    x2_min, x2_max = -0.35, 2.05
    y2_min, y2_max = -0.15, 2.30

    def to_px2(wx, wy):
        u = (wx - x2_min) / (x2_max - x2_min)
        v = 1.0 - (wy - y2_min) / (y2_max - y2_min)
        return hx0 + u * (hx1 - hx0), hy0 + v * (hy1 - hy0)

    for xv in (0.0, 0.5, 1.0, 1.5):
        sx, _ = to_px2(xv, 0)
        draw.line((sx, hy0 + 1, sx, hy1 - 1), fill=GRID, width=1)
        draw.text((sx - 12, hy1 + 6), f"{xv:.1f}", fill=MUTED, font=f_small)
    for yv in (0.0, 0.5, 1.0, 1.5, 2.0):
        _, sy = to_px2(0, yv)
        draw.line((hx0 + 1, sy, hx1 - 1, sy), fill=GRID, width=1)
        draw.text((p2x0 + 10, sy - 6), f"{yv:4.1f}", fill=MUTED, font=f_small)
    draw.text((hx0 + (hx1 - hx0) // 2 - 42, py1 - 18), "World X (m)", fill=MUTED, font=f_small)

    fab_colors = [
        (120, 136, 160),  # iter 0
        VIOLET,           # iter 1
        AMBER,            # iter 3
        CYAN,             # iter 8 (converged)
    ]
    fab_widths = [2, 2, 2, 3]

    for idx, snap in enumerate(data["fabrikSnaps"]):
        col = fab_colors[idx]
        w = fab_widths[idx]
        pts = [to_px2(p[0], p[1]) for p in snap["joints"]]
        for i in range(len(pts) - 1):
            if idx == 0:
                draw_dashed_line(draw, pts[i], pts[i + 1], col, width=2, dash=6, gap=4)
            else:
                draw.line((pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1]), fill=col, width=w)
        for j_i, pt in enumerate(pts):
            rad = 5 if j_i == 0 else (4 if idx == 3 else 3)
            draw.ellipse((pt[0] - rad, pt[1] - rad, pt[0] + rad, pt[1] + rad), fill=col, outline=PLOT_BG, width=1)

    # Target marker (ample clearance from right plot border)
    tgt_pt = to_px2(*data["fabrikTarget"])
    draw_cross_marker(draw, tgt_pt, 7, CORAL, width=2)
    draw.text((tgt_pt[0] + 12, tgt_pt[1] - 8), "Target", fill=CORAL, font=f_small)

    # Pinned root annotation
    root_pt = to_px2(0.0, 0.0)
    draw.text((root_pt[0] + 10, root_pt[1] + 6), "Pinned Root (0,0)", fill=TEXT, font=f_small)

    # Legend with exact measured per-iteration end-effector error (top-right)
    lx2, ly2 = hx1 - 216, hy0 + 10
    draw.rounded_rectangle((lx2, ly2, hx1 - 10, ly2 + 94), radius=6, fill=(18, 25, 38, 230), outline=BORDER, width=1)
    for idx, snap in enumerate(data["fabrikSnaps"]):
        col = fab_colors[idx]
        yy = ly2 + 16 + idx * 19
        draw.line((lx2 + 10, yy, lx2 + 30, yy), fill=col, width=fab_widths[idx])
        err_mm = snap["error"] * 1000.0
        lbl = f"iter {snap['iter']:d}: err={err_mm:6.2f} mm"
        draw.text((lx2 + 38, yy - 6), lbl, fill=col, font=f_small)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "ik-solvers.png")
    img.save(out_path, optimize=True)
    sz_kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({sz_kb:.1f} KB)")


if __name__ == "__main__":
    render()
