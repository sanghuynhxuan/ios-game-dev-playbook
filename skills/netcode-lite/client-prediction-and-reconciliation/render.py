#!/usr/bin/env python3
"""Generates media/prediction.png from ClientPrediction.swift + main.swift --dump."""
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
        exe = os.path.join(td, "pred_dump")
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
    GREEN = (74, 222, 128)
    CORAL = (245, 102, 128)

    img = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(img)

    f_title = load_font(22)
    f_sub = load_font(14)
    f_label = load_font(13)
    f_mono = load_font(12, mono=True)

    draw.text((28, 14), "Client-Side Prediction & Authoritative Reconciliation (120 ms RTT)", fill=TEXT, font=f_title)
    draw.text(
        (28, 42),
        "Left: X position under 120 ms RTT + server knockback bump   |   Right: Reconciliation error decaying to zero under 15% packet loss",
        fill=MUTED,
        font=f_sub,
    )

    left_box = (28, 72, 588, 536)
    right_box = (612, 72, 1172, 536)
    for box in (left_box, right_box):
        draw.rounded_rectangle(box, radius=10, fill=PANEL_BG, outline=BORDER, width=1)

    # --- LEFT PANEL: Position vs Time ---
    draw.text((left_box[0] + 16, left_box[1] + 12), "Position X vs Time (120 ms RTT + Server Knockback at t=1.0 s)", fill=TEXT, font=f_sub)
    lx0, ly0, lx1, ly1 = left_box[0] + 58, left_box[1] + 44, left_box[2] - 20, left_box[3] - 48
    draw.rectangle((lx0, ly0, lx1, ly1), fill=PLOT_BG, outline=BORDER, width=1)

    lt = np.array(data["left"]["t"])
    l_pred = np.array(data["left"]["predicted"])
    l_srv = np.array(data["left"]["server"])
    l_vis = np.array(data["left"]["visual"])

    x_min, x_max = 0.0, 3.0
    y_min = -0.5
    y_max = float(max(np.max(l_pred), np.max(l_srv), np.max(l_vis))) + 1.8

    def l_pt(t, y):
        u = (t - x_min) / (x_max - x_min)
        v = 1.0 - (y - y_min) / (y_max - y_min)
        return lx0 + u * (lx1 - lx0), ly0 + v * (ly1 - ly0)

    # Grid
    for gx in [0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0]:
        px, _ = l_pt(gx, 0)
        draw.line((px, ly0, px, ly1), fill=GRID, width=1)
        draw.text((px - 11, ly1 + 6), f"{gx:.1f}", fill=MUTED, font=f_mono)
    y_ticks = [0, 3, 6, 9, 12, 15]
    for gy in y_ticks:
        if gy <= y_max:
            _, py = l_pt(0, gy)
            draw.line((lx0, py, lx1, py), fill=GRID, width=1)
            draw.text((lx0 - 30, py - 6), f"{gy:2d}", fill=MUTED, font=f_mono)

    draw.text(((lx0 + lx1) // 2 - 34, ly1 + 26), "Time (s)", fill=MUTED, font=f_label)
    draw.text((left_box[0] + 10, ly0 + 4), "X (u)", fill=MUTED, font=f_label)

    # Knockback vertical marker at t = 1.0 s
    bx, _ = l_pt(1.0, 0)
    draw.line((bx, ly0, bx, ly1), fill=CORAL, width=1)
    draw.text((bx + 6, ly1 - 24), "Server bump @ 1.0s", fill=CORAL, font=f_mono)

    pred_pts = [l_pt(t, y) for t, y in zip(lt, l_pred)]
    srv_pts = [l_pt(t, y) for t, y in zip(lt, l_srv)]
    vis_pts = [l_pt(t, y) for t, y in zip(lt, l_vis)]

    draw.line(srv_pts, fill=AMBER, width=3)
    draw.line(pred_pts, fill=CYAN, width=2)
    draw.line(vis_pts, fill=GREEN, width=3)

    # Callout for smooth catch-up after reconcile
    snap_idx = int(np.argmax(np.abs(np.diff(l_pred)))) + 1
    sx, sy = l_pt(float(lt[snap_idx]), float(l_pred[snap_idx]))
    draw.ellipse((sx - 5, sy - 5, sx + 5, sy + 5), fill=CYAN, outline=TEXT, width=1)
    draw.text((sx + 10, sy + 6), f"Reconcile snap ({data['left']['maxReconError']:.2f} u)", fill=CYAN, font=f_mono)

    # Left Legend (top-left open area)
    draw.rounded_rectangle((lx0 + 10, ly0 + 10, lx0 + 270, ly0 + 88), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.line((lx0 + 20, ly0 + 25, lx0 + 44, ly0 + 25), fill=CYAN, width=3)
    draw.text((lx0 + 52, ly0 + 18), "Client Predicted (auth replay)", fill=TEXT, font=f_mono)
    draw.line((lx0 + 20, ly0 + 47, lx0 + 44, ly0 + 47), fill=AMBER, width=3)
    draw.text((lx0 + 52, ly0 + 40), "Server Authoritative", fill=TEXT, font=f_mono)
    draw.line((lx0 + 20, ly0 + 69, lx0 + 44, ly0 + 69), fill=GREEN, width=3)
    draw.text((lx0 + 52, ly0 + 62), "Reconciled Visual (smoothed)", fill=GREEN, font=f_mono)

    # --- RIGHT PANEL: Reconciliation Error under 15% Packet Loss ---
    draw.text((right_box[0] + 16, right_box[1] + 12), "Reconciliation Error Magnitude (120 ms RTT, 15% Loss, 15 ms Jitter)", fill=TEXT, font=f_sub)
    rx0, ry0, rx1, ry1 = right_box[0] + 58, right_box[1] + 44, right_box[2] - 20, right_box[3] - 48
    draw.rectangle((rx0, ry0, rx1, ry1), fill=PLOT_BG, outline=BORDER, width=1)

    rt = np.array(data["right"]["t"])
    r_raw = np.array(data["right"]["rawReconError"])
    r_vis = np.array(data["right"]["visualOffset"])

    rx_min, rx_max = 0.0, 3.5
    ry_min, ry_max = 0.0, max(0.68, float(max(np.max(r_raw), np.max(r_vis))) * 1.50)

    def r_pt(t, y):
        u = (t - rx_min) / (rx_max - rx_min)
        v = 1.0 - (y - ry_min) / (ry_max - ry_min)
        return rx0 + u * (rx1 - rx0), ry0 + v * (ry1 - ry0)

    # Shaded settling zone (t >= 2.2s, inputs stopped)
    sx0, _ = r_pt(2.2, 0)
    sx1, _ = r_pt(3.5, 0)
    draw.rectangle((sx0, ry0 + 1, sx1 - 1, ry1 - 1), fill=(18, 34, 34))
    draw.text((sx0 + 10, ry0 + 14), "Inputs stopped", fill=GREEN, font=f_mono)
    draw.text((sx0 + 10, ry0 + 30), f"Final drift: {data['right']['finalDrift']:.5f}", fill=GREEN, font=f_mono)

    for gx in [0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5]:
        px, _ = r_pt(gx, 0)
        draw.line((px, ry0, px, ry1), fill=GRID, width=1)
        draw.text((px - 11, ry1 + 6), f"{gx:.1f}", fill=MUTED, font=f_mono)
    for gy in [0.0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6]:
        if gy <= ry_max + 1e-6:
            _, py = r_pt(0, gy)
            draw.line((rx0, py, rx1, py), fill=GRID, width=1)
            draw.text((rx0 - 38, py - 6), f"{gy:.1f}", fill=MUTED, font=f_mono)

    draw.text(((rx0 + rx1) // 2 - 34, ry1 + 26), "Time (s)", fill=MUTED, font=f_label)
    draw.text((right_box[0] + 6, ry0 + 4), "Err (u)", fill=MUTED, font=f_label)

    # Raw reconciliation spikes as vertical stems
    _, base_y = r_pt(0, 0)
    for t, e in zip(rt, r_raw):
        if e > 1e-4:
            px, py = r_pt(float(t), float(e))
            draw.line((px, base_y, px, py), fill=CORAL, width=2)
            draw.ellipse((px - 2, py - 2, px + 2, py + 2), fill=CORAL)

    # Visual smoothing residual offset curve
    vis_err_pts = [r_pt(float(t), float(e)) for t, e in zip(rt, r_vis)]
    draw.line(vis_err_pts, fill=CYAN, width=3)

    # Right Legend (top-left)
    draw.rounded_rectangle((rx0 + 10, ry0 + 10, rx0 + 278, ry0 + 82), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.line((rx0 + 20, ry0 + 26, rx0 + 44, ry0 + 26), fill=CORAL, width=3)
    draw.text((rx0 + 52, ry0 + 19), "Raw reconcile correction spike", fill=CORAL, font=f_mono)
    draw.line((rx0 + 20, ry0 + 48, rx0 + 44, ry0 + 48), fill=CYAN, width=3)
    draw.text((rx0 + 52, ry0 + 41), "|Visual offset| (exp decay)", fill=CYAN, font=f_mono)
    draw.text((rx0 + 20, ry0 + 61), f"Drops: C2S={data['right']['c2sDropped']}, S2C={data['right']['s2cDropped']}", fill=MUTED, font=f_mono)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "prediction.png")
    img.save(out_path, format="PNG", optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    render()
