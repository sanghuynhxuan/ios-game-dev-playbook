#!/usr/bin/env python3
"""Generates media/spring-bones.png from SpringBoneChain.swift + main.swift --dump."""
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
        exe = os.path.join(td, "spring_dump")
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

    img = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(img, "RGBA")

    f_title = load_font(22)
    f_sub = load_font(14)
    f_head = load_font(15)
    f_small = load_font(11, mono=True)

    draw.text((24, 14), "Secondary Motion: Verlet Spring-Bone Chain & Sphere Colliders", fill=TEXT, font=f_title)
    draw.text(
        (24, 42),
        "6-segment cape/scarf chain: inertial sprint lag + damped overshoot stop, and exact sphere-surface deflection",
        fill=MUTED,
        font=f_sub,
    )

    margin_x = 24
    gap = 20
    panel_w = (W - 2 * margin_x - gap) // 2
    py0, py1 = 76, H - 22

    # --- Panel 1 (Left): Sprint + Sudden Stop Sequence ---
    p1x0, p1x1 = margin_x, margin_x + panel_w
    draw.rounded_rectangle((p1x0, py0, p1x1, py1), radius=8, fill=PANEL_BG, outline=BORDER, width=1)
    draw.text((p1x0 + 16, py0 + 12), "1. Sprint Lag & Sudden-Stop Damped Overshoot", fill=TEXT, font=f_head)
    draw.text((p1x0 + 16, py0 + 34), "Root sprints +4.8 m/s (0..0.45s), halts at x=2.16 m; 120 Hz sub-stepped", fill=MUTED, font=f_small)

    gx0, gy0, gx1, gy1 = p1x0 + 46, py0 + 58, p1x1 - 18, py1 - 40
    draw.rectangle((gx0, gy0, gx1, gy1), fill=PLOT_BG, outline=(40, 50, 72), width=1)

    x1_min, x1_max = -0.45, 3.25
    y1_min, y1_max = 0.15, 1.85

    def to_px1(wx, wy):
        u = (wx - x1_min) / (x1_max - x1_min)
        v = 1.0 - (wy - y1_min) / (y1_max - y1_min)
        return gx0 + u * (gx1 - gx0), gy0 + v * (gy1 - gy0)

    for xv in (0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0):
        sx, _ = to_px1(xv, 0)
        draw.line((sx, gy0 + 1, sx, gy1 - 1), fill=GRID, width=1)
        draw.text((sx - 10, gy1 + 6), f"{xv:.1f}", fill=MUTED, font=f_small)
    for yv in (0.5, 1.0, 1.5):
        _, sy = to_px1(0, yv)
        draw.line((gx0 + 1, sy, gx1 - 1, sy), fill=GRID, width=1)
        draw.text((p1x0 + 10, sy - 6), f"{yv:4.1f}", fill=MUTED, font=f_small)
    draw.text((gx0 + (gx1 - gx0) // 2 - 42, py1 - 18), "World X (m)", fill=MUTED, font=f_small)

    # Root motion rail + arrow
    trail = [to_px1(p[0], p[1]) for p in data["rootTrail"]]
    if len(trail) >= 2:
        draw_dashed_line(draw, trail[0], trail[-1], (148, 163, 184, 150), width=2, dash=6, gap=5)
        ax, ay = trail[-1]
        draw.polygon([(ax + 4, ay), (ax - 7, ay - 5), (ax - 7, ay + 5)], fill=(148, 163, 184))
        draw.text((trail[0][0] + 68, trail[0][1] - 18), "Root sprint (+4.8 m/s) -> Stop", fill=MUTED, font=f_small)

    snap_colors = [(148, 163, 184), CYAN, CORAL, GREEN]
    for idx, snap in enumerate(data["sprintSnaps"]):
        col = snap_colors[idx]
        pts = [to_px1(p[0], p[1]) for p in snap["nodes"]]
        for i in range(len(pts) - 1):
            draw.line((pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1]), fill=col, width=3)
        for j_i, pt in enumerate(pts):
            rad = 5 if j_i == 0 else 3
            draw.ellipse((pt[0] - rad, pt[1] - rad, pt[0] + rad, pt[1] + rad), fill=col, outline=PLOT_BG, width=1)

    # Legend inside panel 1 (bottom-center-left, clear of all 4 chains)
    lx1, ly1 = gx0 + 92, gy1 - 92
    draw.rounded_rectangle((lx1, ly1, lx1 + 198, gy1 - 8), radius=6, fill=(18, 25, 38, 232), outline=BORDER, width=1)
    for idx, snap in enumerate(data["sprintSnaps"]):
        col = snap_colors[idx]
        yy = ly1 + 14 + idx * 18
        draw.line((lx1 + 10, yy, lx1 + 30, yy), fill=col, width=3)
        draw.text((lx1 + 38, yy - 6), snap["label"], fill=col, font=f_small)

    # --- Panel 2 (Right): Torso Sphere Collider Deflection ---
    p2x0, p2x1 = p1x1 + gap, p1x1 + gap + panel_w
    draw.rounded_rectangle((p2x0, py0, p2x1, py1), radius=8, fill=PANEL_BG, outline=BORDER, width=1)
    draw.text((p2x0 + 16, py0 + 12), "2. Torso Sphere Collider (Without vs With Constraint)", fill=TEXT, font=f_head)
    draw.text((p2x0 + 16, py0 + 34), "Exact sphere-bone-shell intersection keeps zero clip & exact bone lengths", fill=MUTED, font=f_small)

    hx0, hy0, hx1, hy1 = p2x0 + 46, py0 + 58, p2x1 - 18, py1 - 40
    draw.rectangle((hx0, hy0, hx1, hy1), fill=PLOT_BG, outline=(40, 50, 72), width=1)

    # Keep equal aspect ratio so the torso sphere renders as a true circle!
    plot_w = hx1 - hx0
    plot_h = hy1 - hy0
    y2_min, y2_max = 0.25, 1.65
    y_span = y2_max - y2_min
    x_span = y_span * (plot_w / plot_h)
    x_center = 0.35
    x2_min = x_center - 0.5 * x_span
    x2_max = x_center + 0.5 * x_span

    def to_px2(wx, wy):
        u = (wx - x2_min) / (x2_max - x2_min)
        v = 1.0 - (wy - y2_min) / (y2_max - y2_min)
        return hx0 + u * plot_w, hy0 + v * plot_h

    for xv in (-0.5, 0.0, 0.5, 1.0):
        sx, _ = to_px2(xv, 0)
        if hx0 + 4 < sx < hx1 - 4:
            draw.line((sx, hy0 + 1, sx, hy1 - 1), fill=GRID, width=1)
            draw.text((sx - 12, hy1 + 6), f"{xv:.1f}", fill=MUTED, font=f_small)
    for yv in (0.5, 1.0, 1.5):
        _, sy = to_px2(0, yv)
        draw.line((hx0 + 1, sy, hx1 - 1, sy), fill=GRID, width=1)
        draw.text((p2x0 + 10, sy - 6), f"{yv:4.1f}", fill=MUTED, font=f_small)
    draw.text((hx0 + plot_w // 2 - 42, py1 - 18), "World X (m)", fill=MUTED, font=f_small)

    # Draw torso sphere collider + external label in open dark space with orange leader tick
    sph = data["sphere"]
    scx, scy = to_px2(sph["cx"], sph["cy"])
    sr_px = sph["r"] / x_span * plot_w
    draw.ellipse((scx - sr_px, scy - sr_px, scx + sr_px, scy + sr_px),
                 fill=(248, 180, 58, 38), outline=AMBER, width=2)
    # Place label cleanly to the right of the circle (below legend box) with a crisp leader line
    lbl_x = scx + sr_px + 26
    lbl_y = scy - 24
    draw.line((scx + sr_px + 3, scy - 12, lbl_x - 5, scy - 12), fill=AMBER, width=2)
    draw.text((lbl_x, lbl_y), "Torso Sphere", fill=AMBER, font=f_small)
    draw.text((lbl_x, lbl_y + 15), f"(r = {sph['r']:.2f} m)", fill=MUTED, font=f_small)

    # Wind direction arrow (top-left)
    w_pt0 = to_px2(-0.42, 1.52)
    w_pt1 = to_px2(-0.14, 1.52)
    draw.line((w_pt0[0], w_pt0[1], w_pt1[0], w_pt1[1]), fill=(125, 211, 252), width=2)
    draw.polygon([(w_pt1[0] + 4, w_pt1[1]), (w_pt1[0] - 6, w_pt1[1] - 4), (w_pt1[0] - 6, w_pt1[1] + 4)], fill=(125, 211, 252))
    draw.text((w_pt0[0], w_pt0[1] - 16), "Wind +X", fill=(125, 211, 252), font=f_small)

    # Without collision (coral dashed clipping through sphere)
    nc_pts = [to_px2(p[0], p[1]) for p in data["noCollisionNodes"]]
    for i in range(len(nc_pts) - 1):
        draw_dashed_line(draw, nc_pts[i], nc_pts[i + 1], CORAL, width=2, dash=6, gap=5)
    for pt in nc_pts[1:]:
        draw.ellipse((pt[0] - 3, pt[1] - 3, pt[0] + 3, pt[1] + 3), fill=CORAL)

    # With collision (cyan solid wrapping outside sphere)
    wc_pts = [to_px2(p[0], p[1]) for p in data["withCollisionNodes"]]
    for i in range(len(wc_pts) - 1):
        draw.line((wc_pts[i][0], wc_pts[i][1], wc_pts[i + 1][0], wc_pts[i + 1][1]), fill=CYAN, width=3)
    for j_i, pt in enumerate(wc_pts):
        rad = 5 if j_i == 0 else 4
        draw.ellipse((pt[0] - rad, pt[1] - rad, pt[0] + rad, pt[1] + rad), fill=CYAN, outline=PLOT_BG, width=1)
    draw.text((wc_pts[0][0] + 10, wc_pts[0][1] - 8), "Anchor Root", fill=TEXT, font=f_small)

    # Legend inside panel 2 (top-right)
    lx2, ly2 = hx1 - 210, hy0 + 10
    draw.rounded_rectangle((lx2, ly2, hx1 - 8, ly2 + 72), radius=6, fill=(18, 25, 38, 232), outline=BORDER, width=1)
    draw_dashed_line(draw, (lx2 + 10, ly2 + 16), (lx2 + 32, ly2 + 16), CORAL, width=2, dash=5, gap=4)
    draw.text((lx2 + 38, ly2 + 10), "No collider (clips)", fill=CORAL, font=f_small)
    draw.line((lx2 + 10, ly2 + 36, lx2 + 32, ly2 + 36), fill=CYAN, width=3)
    draw.text((lx2 + 38, ly2 + 30), "With sphere push-out", fill=CYAN, font=f_small)
    draw.ellipse((lx2 + 15, ly2 + 50, lx2 + 27, ly2 + 62), outline=AMBER, width=2)
    draw.text((lx2 + 38, ly2 + 50), "Torso sphere collider", fill=AMBER, font=f_small)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "spring-bones.png")
    img.save(out_path, optimize=True)
    sz_kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({sz_kb:.1f} KB)")


if __name__ == "__main__":
    render()
