#!/usr/bin/env python3
"""Generates media/interpolation.png from SnapshotInterpolation.swift + main.swift --dump."""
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
        exe = os.path.join(td, "interp_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swifts, "-o", exe],
            check=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout)


def draw_dashed_line(draw, pts, fill, width=2, dash_every=2):
    for i in range(len(pts) - 1):
        if (i % (dash_every * 2)) < dash_every:
            draw.line([pts[i], pts[i + 1]], fill=fill, width=width)


def render():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = run_swift_dump(skill_dir)

    W, H = 1200, 560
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
    draw = ImageDraw.Draw(img)

    f_title = load_font(22)
    f_sub = load_font(14)
    f_label = load_font(13)
    f_mono = load_font(12, mono=True)

    draw.text((28, 14), "Snapshot Interpolation & Bounded Dead-Reckoning (20 Hz -> 60 Hz)", fill=TEXT, font=f_title)
    draw.text(
        (28, 42),
        "Left: 2D curved trajectory (Linear vs Cubic Hermite)   |   Right: Packet-drop blackout with bounded extrapolation clamp & smooth recovery",
        fill=MUTED,
        font=f_sub,
    )

    left_box = (28, 72, 588, 536)
    right_box = (612, 72, 1172, 536)
    for box in (left_box, right_box):
        draw.rounded_rectangle(box, radius=10, fill=PANEL_BG, outline=BORDER, width=1)

    # --- LEFT PANEL: 2D Curved Trajectory ---
    draw.text((left_box[0] + 16, left_box[1] + 12), "2D Curved Trajectory (Sparse 20 Hz Snapshots -> 60 Hz)", fill=TEXT, font=f_sub)
    lx0, ly0, lx1, ly1 = left_box[0] + 54, left_box[1] + 44, left_box[2] - 20, left_box[3] - 48
    draw.rectangle((lx0, ly0, lx1, ly1), fill=PLOT_BG, outline=BORDER, width=1)

    snaps = np.array(data["left"]["snapshots"])
    truth = np.array(data["left"]["truth"])
    lin = np.array(data["left"]["linear"])
    her = np.array(data["left"]["hermite"])

    # Compute bounds with headroom at top for legend
    x_min, x_max = float(np.min(truth[:, 0])) - 1.2, float(np.max(truth[:, 0])) + 1.2
    y_min, y_max = float(np.min(truth[:, 1])) - 1.4, float(np.max(truth[:, 1])) + 4.4

    def l_pt(wx, wy):
        u = (wx - x_min) / (x_max - x_min)
        v = 1.0 - (wy - y_min) / (y_max - y_min)
        return lx0 + u * (lx1 - lx0), ly0 + v * (ly1 - ly0)

    for gx in range(-6, 9, 2):
        if x_min <= gx <= x_max:
            px, _ = l_pt(gx, 0)
            draw.line((px, ly0, px, ly1), fill=GRID, width=1)
            draw.text((px - 8, ly1 + 6), f"{gx}", fill=MUTED, font=f_mono)
    for gy in range(-4, 9, 2):
        if y_min <= gy <= y_max:
            _, py = l_pt(0, gy)
            draw.line((lx0, py, lx1, py), fill=GRID, width=1)
            draw.text((lx0 - 28, py - 6), f"{gy}", fill=MUTED, font=f_mono)

    draw.text(((lx0 + lx1) // 2 - 36, ly1 + 26), "World X (u)", fill=MUTED, font=f_label)
    draw.text((left_box[0] + 10, ly0 + 4), "Y (u)", fill=MUTED, font=f_label)

    lin_pts = [l_pt(p[0], p[1]) for p in lin]
    her_pts = [l_pt(p[0], p[1]) for p in her]

    draw.line(lin_pts, fill=CORAL, width=2)
    draw.line(her_pts, fill=CYAN, width=3)

    for p in snaps:
        px, py = l_pt(p[0], p[1])
        draw.ellipse((px - 3.5, py - 3.5, px + 3.5, py + 3.5), fill=AMBER, outline=(18, 22, 32), width=1)

    # Start marker
    st_px = l_pt(truth[0, 0], truth[0, 1])
    draw.ellipse((st_px[0] - 5, st_px[1] - 5, st_px[0] + 5, st_px[1] + 5), fill=GREEN, outline=TEXT, width=1)
    draw.text((st_px[0] - 46, st_px[1] - 18), "Start", fill=GREEN, font=f_mono)

    # Left Legend
    lin_rms = data["left"]["linearRMS"]
    her_rms = data["left"]["hermiteRMS"]
    draw.rounded_rectangle((lx0 + 10, ly0 + 10, lx0 + 320, ly0 + 88), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.ellipse((lx0 + 24, ly0 + 21, lx0 + 32, ly0 + 29), fill=AMBER)
    draw.text((lx0 + 42, ly0 + 17), "20 Hz server snapshots (w/ drops)", fill=AMBER, font=f_mono)
    draw.line((lx0 + 18, ly0 + 46, lx0 + 36, ly0 + 46), fill=CORAL, width=3)
    draw.text((lx0 + 42, ly0 + 39), f"Linear 60 Hz (RMS={lin_rms:.4f} u)", fill=CORAL, font=f_mono)
    draw.line((lx0 + 18, ly0 + 68, lx0 + 36, ly0 + 68), fill=CYAN, width=3)
    draw.text((lx0 + 42, ly0 + 61), f"Cubic Hermite 60 Hz (RMS={her_rms:.5f} u)", fill=CYAN, font=f_mono)

    # --- RIGHT PANEL: X vs Time During Packet Drop ---
    draw.text((right_box[0] + 16, right_box[1] + 12), "X vs Time: Packet Blackout, Bounded Clamp & Smooth Recovery", fill=TEXT, font=f_sub)
    rx0, ry0, rx1, ry1 = right_box[0] + 56, right_box[1] + 44, right_box[2] - 20, right_box[3] - 48
    draw.rectangle((rx0, ry0, rx1, ry1), fill=PLOT_BG, outline=BORDER, width=1)

    rt = np.array(data["right"]["t"])
    r_true = np.array(data["right"]["trueX"])
    r_bnd = np.array(data["right"]["boundedX"])
    r_unb = np.array(data["right"]["unboundedX"])
    r_snaps = np.array(data["right"]["snapshots"])
    d_start = data["right"]["dropStart"]
    d_end = data["right"]["dropEnd"]

    rx_min, rx_max = 0.0, 2.0
    ry_min, ry_max = 0.0, 14.5

    def r_pt(t, x):
        u = (t - rx_min) / (rx_max - rx_min)
        v = 1.0 - (x - ry_min) / (ry_max - ry_min)
        return rx0 + u * (rx1 - rx0), ry0 + v * (ry1 - ry0)

    # Shaded packet drop window
    dx0, _ = r_pt(d_start, 0)
    dx1, _ = r_pt(d_end, 0)
    draw.rectangle((dx0, ry0 + 1, dx1, ry1 - 1), fill=(48, 22, 32))

    for gx in [0.0, 0.4, 0.8, 1.2, 1.6, 2.0]:
        px, _ = r_pt(gx, 0)
        draw.line((px, ry0, px, ry1), fill=GRID, width=1)
        draw.text((px - 11, ry1 + 6), f"{gx:.1f}", fill=MUTED, font=f_mono)
    for gy in [0, 2, 4, 6, 8, 10, 12]:
        _, py = r_pt(0, gy)
        draw.line((rx0, py, rx1, py), fill=GRID, width=1)
        draw.text((rx0 - 28, py - 6), f"{gy:2d}", fill=MUTED, font=f_mono)

    draw.text(((rx0 + rx1) // 2 - 48, ry1 + 26), "Render Time (s)", fill=MUTED, font=f_label)
    draw.text((right_box[0] + 10, ry0 + 4), "X (u)", fill=MUTED, font=f_label)

    # Curves
    true_pts = [r_pt(t, x) for t, x in zip(rt, r_true)]
    bnd_pts = [r_pt(t, x) for t, x in zip(rt, r_bnd)]
    unb_pts = [r_pt(t, x) for t, x in zip(rt, r_unb)]

    draw.line(true_pts, fill=(140, 155, 180), width=2)
    draw_dashed_line(draw, unb_pts, fill=CORAL, width=2, dash_every=2)
    draw.line(bnd_pts, fill=CYAN, width=3)

    for p in r_snaps:
        if rx_min <= p[0] <= rx_max:
            px, py = r_pt(p[0], p[1])
            draw.ellipse((px - 3, py - 3, px + 3, py + 3), fill=AMBER, outline=(18, 22, 32), width=1)

    # Short vertical amber guide at clamp onset (stopped well above bottom blackout label and below legend)
    clamp_t = d_start + data["right"]["maxExtrapSec"]
    clamp_idx = int(np.argmin(np.abs(rt - clamp_t)))
    cpx, cpy = r_pt(float(rt[clamp_idx]), float(r_bnd[clamp_idx]))
    draw.line((cpx, cpy - 28, cpx, cpy + 22), fill=AMBER, width=1)
    draw.ellipse((cpx - 5, cpy - 5, cpx + 5, cpy + 5), fill=AMBER, outline=TEXT, width=1)

    # Place blackout caption cleanly at bottom of blackout band (no vertical line crossing it)
    draw.text((dx0 + 6, ry1 - 36), "Packet blackout", fill=CORAL, font=f_mono)
    draw.text((dx0 + 6, ry1 - 21), f"{d_start:.2f}-{d_end:.2f}s", fill=CORAL, font=f_mono)

    # Annotate clamp plateau cleanly below-right in open dark space with short vertical tick up to flat segment
    plat_t = clamp_t + 0.08
    plat_idx = int(np.argmin(np.abs(rt - plat_t)))
    ppx, ppy = r_pt(float(rt[plat_idx]), float(r_bnd[plat_idx]))
    lbl_x, lbl_y = ppx + 12, ppy + 44
    draw.line((ppx, ppy + 5, ppx, lbl_y + 6), fill=AMBER, width=1)
    draw.line((ppx, lbl_y + 6, lbl_x - 4, lbl_y + 6), fill=AMBER, width=1)
    draw.text((lbl_x, lbl_y), "Clamped @ +0.20s", fill=AMBER, font=f_mono)

    # Right Legend (top-left)
    draw.rounded_rectangle((rx0 + 10, ry0 + 10, rx0 + 276, ry0 + 108), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.line((rx0 + 20, ry0 + 24, rx0 + 42, ry0 + 24), fill=(140, 155, 180), width=2)
    draw.text((rx0 + 50, ry0 + 17), "Server ground truth X", fill=MUTED, font=f_mono)
    draw.line((rx0 + 20, ry0 + 46, rx0 + 42, ry0 + 46), fill=CYAN, width=3)
    draw.text((rx0 + 50, ry0 + 39), "Bounded extrap + recovery", fill=CYAN, font=f_mono)
    draw.line((rx0 + 20, ry0 + 68, rx0 + 42, ry0 + 68), fill=CORAL, width=2)
    draw.text((rx0 + 50, ry0 + 61), "Unbounded extrap (flies off)", fill=CORAL, font=f_mono)
    draw.ellipse((rx0 + 27, ry0 + 86, rx0 + 35, ry0 + 94), fill=AMBER)
    draw.text((rx0 + 50, ry0 + 83), "Received 20 Hz snapshots", fill=AMBER, font=f_mono)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "interpolation.png")
    img.save(out_path, format="PNG", optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    render()
