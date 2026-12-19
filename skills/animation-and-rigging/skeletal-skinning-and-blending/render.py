#!/usr/bin/env python3
"""Generates media/skinning.png from SkeletalSkinning.swift + main.swift --dump."""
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
        exe = os.path.join(td, "skinning_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swifts, "-o", exe],
            check=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout)


def draw_dashed_line(draw, p0, p1, color, width=2, dash=8, gap=6):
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
        draw.line(
            (x0 + ux * pos, y0 + uy * pos, x0 + ux * end, y0 + uy * end),
            fill=color,
            width=width,
        )
        pos += dash + gap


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
    f_mono = load_font(12, mono=True)
    f_small = load_font(11, mono=True)

    draw.text((24, 14), "4-Bone LBS Skinning & Shortest-Arc Pose Crossfade", fill=TEXT, font=f_title)
    draw.text(
        (24, 42),
        "3-bone arm demo (4-bone LBS deformer): bind vs 75 deg bend envelope and Idle -> Swing slerp",
        fill=MUTED,
        font=f_sub,
    )

    margin_x = 24
    gap = 20
    panel_w = (W - 2 * margin_x - gap) // 2
    py0, py1 = 76, H - 22

    # --- Panel 1 (Left): Bind vs Bent 75 deg LBS Mesh ---
    p1x0, p1x1 = margin_x, margin_x + panel_w
    draw.rounded_rectangle((p1x0, py0, p1x1, py1), radius=8, fill=PANEL_BG, outline=BORDER, width=1)
    draw.text((p1x0 + 16, py0 + 12), "1. 4-Bone LBS on 3-Bone Arm (Bind vs 75 deg Bend)", fill=TEXT, font=f_head)
    draw.text((p1x0 + 16, py0 + 34), "Smooth elbow weight gradient prevents rigid-bone crease/tearing", fill=MUTED, font=f_small)

    gx0, gy0, gx1, gy1 = p1x0 + 46, py0 + 58, p1x1 - 18, py1 - 40
    draw.rectangle((gx0, gy0, gx1, gy1), fill=PLOT_BG, outline=(40, 50, 72), width=1)

    x_min, x_max = -0.35, 2.55
    y_min, y_max = -0.55, 1.85

    def to_px1(wx, wy):
        u = (wx - x_min) / (x_max - x_min)
        v = 1.0 - (wy - y_min) / (y_max - y_min)
        return gx0 + u * (gx1 - gx0), gy0 + v * (gy1 - gy0)

    # Grid + axes
    for xv in (0.0, 0.5, 1.0, 1.5, 2.0, 2.5):
        sx, _ = to_px1(xv, 0)
        draw.line((sx, gy0 + 1, sx, gy1 - 1), fill=GRID, width=1)
        draw.text((sx - 12, gy1 + 6), f"{xv:.1f}", fill=MUTED, font=f_small)
    for yv in (-0.5, 0.0, 0.5, 1.0, 1.5):
        _, sy = to_px1(0, yv)
        draw.line((gx0 + 1, sy, gx1 - 1, sy), fill=GRID, width=1)
        draw.text((p1x0 + 10, sy - 6), f"{yv:4.1f}", fill=MUTED, font=f_small)
    draw.text((gx0 + (gx1 - gx0) // 2 - 42, py1 - 18), "World X (m)", fill=MUTED, font=f_small)

    # Bind pose sleeve polygon (muted ghost)
    bind_top = [to_px1(p[0], p[1]) for p in data["bindTop"]]
    bind_bot = [to_px1(p[0], p[1]) for p in data["bindBottom"]]
    bind_poly = bind_top + list(reversed(bind_bot))
    draw.polygon(bind_poly, fill=(100, 116, 139, 45), outline=(100, 116, 139, 150))

    bind_j = [to_px1(p[0], p[1]) for p in data["bindJoints"]]
    for i in range(len(bind_j) - 1):
        draw_dashed_line(draw, bind_j[i], bind_j[i + 1], (148, 163, 184, 170), width=2)
    for j in bind_j:
        draw.ellipse((j[0] - 4, j[1] - 4, j[0] + 4, j[1] + 4), fill=(148, 163, 184))

    # Bent pose sleeve polygon (cyan translucent fill + crisp outline + cross ribs)
    bent_top = [to_px1(p[0], p[1]) for p in data["bentTop"]]
    bent_bot = [to_px1(p[0], p[1]) for p in data["bentBottom"]]
    bent_poly = bent_top + list(reversed(bent_bot))
    draw.polygon(bent_poly, fill=(56, 204, 242, 55))

    # Draw subtle mesh ribs colored by elbow blend weight
    weights = data["elbowWeights"]
    for i in range(0, len(bent_top), 2):
        w = weights[i]
        # Highlight blend transition zone in amber
        is_blend = 0.05 < w < 0.95
        col = (248, 180, 58, 165) if is_blend else (56, 204, 242, 95)
        draw.line((bent_top[i][0], bent_top[i][1], bent_bot[i][0], bent_bot[i][1]), fill=col, width=1)

    draw.line(bent_top, fill=CYAN, width=2)
    draw.line(bent_bot, fill=CYAN, width=2)
    draw.line((bent_top[0][0], bent_top[0][1], bent_bot[0][0], bent_bot[0][1]), fill=CYAN, width=2)
    draw.line((bent_top[-1][0], bent_top[-1][1], bent_bot[-1][0], bent_bot[-1][1]), fill=CYAN, width=2)

    # Bent skeleton
    bent_j = [to_px1(p[0], p[1]) for p in data["bentJoints"]]
    for i in range(len(bent_j) - 1):
        draw.line((bent_j[i][0], bent_j[i][1], bent_j[i + 1][0], bent_j[i + 1][1]), fill=AMBER, width=3)
    labels = ["Shoulder", "Elbow", "Wrist", "Tip"]
    # Place Elbow & Wrist in open dark space to the right of the sleeve with short leader ticks
    label_specs = [
        ((-14, 30), None),            # Shoulder (cleanly below sleeve)
        ((56, -26), ((10, -4), (50, -19))),  # Elbow (above gray bind line, clear of sleeve)
        ((46, -6),  ((18, 0),  (41, 0))),    # Wrist (cleanly outside right cyan outline)
        ((26, -6),  ((12, 0),  (22, 0))),    # Tip
    ]
    for j, lbl, (off, leader) in zip(bent_j, labels, label_specs):
        draw.ellipse((j[0] - 5, j[1] - 5, j[0] + 5, j[1] + 5), fill=AMBER, outline=PLOT_BG, width=1)
        if leader is not None:
            p0, p1 = leader
            draw.line((j[0] + p0[0], j[1] + p0[1], j[0] + p1[0], j[1] + p1[1]), fill=(203, 213, 225, 180), width=1)
        draw.text((j[0] + off[0], j[1] + off[1]), lbl, fill=TEXT, font=f_small)

    # Legend box inside panel 1 (top-right)
    lx0, ly0 = gx1 - 196, gy0 + 10
    draw.rounded_rectangle((lx0, ly0, gx1 - 8, ly0 + 74), radius=6, fill=(18, 25, 38, 230), outline=BORDER, width=1)
    draw.line((lx0 + 10, ly0 + 16, lx0 + 30, ly0 + 16), fill=(148, 163, 184), width=2)
    draw.text((lx0 + 38, ly0 + 10), "Bind pose (0 deg)", fill=MUTED, font=f_small)
    draw.line((lx0 + 10, ly0 + 36, lx0 + 30, ly0 + 36), fill=CYAN, width=2)
    draw.text((lx0 + 38, ly0 + 30), "LBS sleeve (75 deg)", fill=CYAN, font=f_small)
    draw.line((lx0 + 10, ly0 + 56, lx0 + 30, ly0 + 56), fill=AMBER, width=3)
    draw.text((lx0 + 38, ly0 + 50), "Elbow blend zone", fill=AMBER, font=f_small)

    # --- Panel 2 (Right): Pose Crossfade Idle -> Swing ---
    p2x0, p2x1 = p1x1 + gap, p1x1 + gap + panel_w
    draw.rounded_rectangle((p2x0, py0, p2x1, py1), radius=8, fill=PANEL_BG, outline=BORDER, width=1)
    draw.text((p2x0 + 16, py0 + 12), "2. Shortest-Arc Crossfade (Idle -> Overhead Swing)", fill=TEXT, font=f_head)
    draw.text((p2x0 + 16, py0 + 34), "Per-joint quaternion slerp sweeps smoothly across t = 0.00..1.00", fill=MUTED, font=f_small)

    hx0, hy0, hx1, hy1 = p2x0 + 46, py0 + 58, p2x1 - 18, py1 - 40
    draw.rectangle((hx0, hy0, hx1, hy1), fill=PLOT_BG, outline=(40, 50, 72), width=1)

    x2_min, x2_max = -0.85, 2.25
    y2_min, y2_max = -1.95, 2.35

    def to_px2(wx, wy):
        u = (wx - x2_min) / (x2_max - x2_min)
        v = 1.0 - (wy - y2_min) / (y2_max - y2_min)
        return hx0 + u * (hx1 - hx0), hy0 + v * (hy1 - hy0)

    for xv in (-0.5, 0.0, 0.5, 1.0, 1.5, 2.0):
        sx, _ = to_px2(xv, 0)
        draw.line((sx, hy0 + 1, sx, hy1 - 1), fill=GRID, width=1)
        draw.text((sx - 12, hy1 + 6), f"{xv:.1f}", fill=MUTED, font=f_small)
    for yv in (-1.5, -1.0, -0.5, 0.0, 0.5, 1.0, 1.5, 2.0):
        _, sy = to_px2(0, yv)
        draw.line((hx0 + 1, sy, hx1 - 1, sy), fill=GRID, width=1)
        draw.text((p2x0 + 8, sy - 6), f"{yv:4.1f}", fill=MUTED, font=f_small)
    draw.text((hx0 + (hx1 - hx0) // 2 - 42, py1 - 18), "World X (m)", fill=MUTED, font=f_small)

    # Tip sweep trajectory arc
    arc_pts = [to_px2(p[0], p[1]) for p in data["tipArc"]]
    for i in range(len(arc_pts) - 1):
        draw_dashed_line(draw, arc_pts[i], arc_pts[i + 1], (167, 139, 250, 175), width=2, dash=5, gap=4)

    blend_colors = [
        (148, 163, 184),  # t=0.00 Idle
        CYAN,             # t=0.33
        AMBER,            # t=0.67
        CORAL,            # t=1.00 Swing
    ]
    blend_names = ["t=0.00 (Idle)", "t=0.33", "t=0.67", "t=1.00 (Swing)"]

    for idx, b in enumerate(data["blends"]):
        col = blend_colors[idx]
        pts = [to_px2(p[0], p[1]) for p in b["joints"]]
        for i in range(len(pts) - 1):
            draw.line((pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1]), fill=col, width=3)
        for j_i, pt in enumerate(pts):
            r = 5 if j_i == 0 else 4
            draw.ellipse((pt[0] - r, pt[1] - r, pt[0] + r, pt[1] + r), fill=col, outline=PLOT_BG, width=1)

    # Legend inside panel 2 (bottom-left to avoid overlapping arm sweep)
    lx2, ly2 = hx0 + 10, hy1 - 104
    draw.rounded_rectangle((lx2, ly2, lx2 + 162, hy1 - 10), radius=6, fill=(18, 25, 38, 230), outline=BORDER, width=1)
    for idx, (col, name) in enumerate(zip(blend_colors, blend_names)):
        yy = ly2 + 14 + idx * 18
        draw.line((lx2 + 10, yy, lx2 + 30, yy), fill=col, width=3)
        draw.text((lx2 + 38, yy - 6), name, fill=col, font=f_small)
    draw.line((lx2 + 10, ly2 + 84, lx2 + 30, ly2 + 84), fill=VIOLET, width=2)
    draw.text((lx2 + 38, ly2 + 78), "HandTip arc", fill=VIOLET, font=f_small)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "skinning.png")
    img.save(out_path, optimize=True)
    sz_kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({sz_kb:.1f} KB)")


if __name__ == "__main__":
    render()
