#!/usr/bin/env python3
"""Generates media/rollback.png from RollbackNetcode.swift + main.swift --dump."""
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
        exe = os.path.join(td, "rollback_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swifts, "-o", exe],
            check=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout)


def draw_dashed_segment(draw, p0, p1, fill, width=2, dash=6, gap=4):
    x0, y0 = p0
    x1, y1 = p1
    dx, dy = x1 - x0, y1 - y0
    dist = (dx * dx + dy * dy) ** 0.5
    if dist < 1e-3:
        return
    ux, uy = dx / dist, dy / dist
    pos = 0.0
    while pos < dist:
        end = min(dist, pos + dash)
        draw.line(
            [(x0 + ux * pos, y0 + uy * pos), (x0 + ux * end, y0 + uy * end)],
            fill=fill,
            width=width,
        )
        pos += dash + gap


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
    f_tiny = load_font(11, mono=True)

    draw.text((28, 14), "GGPO-Style Rollback Netcode: Frame Timeline & Input-Delay Tradeoff", fill=TEXT, font=f_title)
    draw.text(
        (28, 42),
        "Left: Local vs confirmed frame progression with rollback re-sim spans (80 ms RTT, delay=0)   |   Right: Re-sim CPU work & max snap vs inputDelay",
        fill=MUTED,
        font=f_sub,
    )

    left_box = (28, 72, 588, 536)
    right_box = (612, 72, 1172, 536)
    for box in (left_box, right_box):
        draw.rounded_rectangle(box, radius=10, fill=PANEL_BG, outline=BORDER, width=1)

    # --- LEFT PANEL: Frame Timeline ---
    draw.text((left_box[0] + 16, left_box[1] + 12), "Frame Timeline (80 ms RTT, inputDelay=0, maxRollback=8)", fill=TEXT, font=f_sub)
    lx0, ly0, lx1, ly1 = left_box[0] + 56, left_box[1] + 44, left_box[2] - 20, left_box[3] - 48
    draw.rectangle((lx0, ly0, lx1, ly1), fill=PLOT_BG, outline=BORDER, width=1)

    tl = data["timeline"]
    t_min, t_max = 0.0, 45.0
    f_min, f_max = -2.0, 48.0

    def l_pt(tick, frame):
        u = (tick - t_min) / (t_max - t_min)
        v = 1.0 - (frame - f_min) / (f_max - f_min)
        return lx0 + u * (lx1 - lx0), ly0 + v * (ly1 - ly0)

    for gx in range(0, 46, 5):
        px, _ = l_pt(gx, 0)
        draw.line((px, ly0, px, ly1), fill=GRID, width=1)
        draw.text((px - 7, ly1 + 6), f"{gx}", fill=MUTED, font=f_mono)
    for gy in range(0, 46, 10):
        _, py = l_pt(0, gy)
        draw.line((lx0, py, lx1, py), fill=GRID, width=1)
        draw.text((lx0 - 28, py - 6), f"{gy:2d}", fill=MUTED, font=f_mono)

    draw.text(((lx0 + lx1) // 2 - 48, ly1 + 26), "Wall-Clock Tick (60 Hz)", fill=MUTED, font=f_label)
    draw.text((left_box[0] + 8, ly0 + 4), "Frame", fill=MUTED, font=f_label)

    # Draw predicted gap band between confirmed and local
    local_pts = [l_pt(row["tick"], row["local"]) for row in tl]
    conf_pts = [l_pt(row["tick"], max(0, row["confirmed"])) for row in tl]

    # Draw rollback re-sim vertical bars first so lines stay crisp
    rb_events = []
    for row in tl:
        if row["rbDepth"] > 0 and row["rbTo"] >= 0:
            p_top = l_pt(row["tick"], row["local"])
            p_bot = l_pt(row["tick"], row["rbTo"])
            draw.line((p_top[0], p_top[1], p_bot[0], p_bot[1]), fill=CORAL, width=5)
            draw.ellipse((p_bot[0] - 4, p_bot[1] - 4, p_bot[0] + 4, p_bot[1] + 4), fill=(255, 235, 90), outline=CORAL, width=1)
            rb_events.append((row["tick"], row["rbTo"], row["local"], row["rbDepth"]))

    draw.line(local_pts, fill=CYAN, width=3)
    draw.line(conf_pts, fill=AMBER, width=3)

    # Annotate one clean rollback event around tick 17..20 in open lower-right area
    annot = next((e for e in rb_events if e[0] >= 16), rb_events[0] if rb_events else None)
    if annot is not None:
        at_t, rb_to, loc_f, depth = annot
        ax, ay = l_pt(at_t, rb_to)
        lbl_x, lbl_y = l_pt(at_t + 6.5, rb_to - 5.5)
        draw.line((ax + 5, ay + 2, lbl_x - 4, lbl_y + 6), fill=CORAL, width=1)
        draw.text((lbl_x, lbl_y - 2), f"Mispredict @ tick {at_t}", fill=(255, 235, 90), font=f_mono)
        draw.text((lbl_x, lbl_y + 13), f"Rewind {depth}f -> replay", fill=CORAL, font=f_mono)

    # Left Legend (top-left open area above diagonal)
    draw.rounded_rectangle((lx0 + 10, ly0 + 10, lx0 + 280, ly0 + 106), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.line((lx0 + 20, ly0 + 25, lx0 + 44, ly0 + 25), fill=CYAN, width=3)
    draw.text((lx0 + 52, ly0 + 18), "Local simulated frame", fill=CYAN, font=f_mono)
    draw.line((lx0 + 20, ly0 + 47, lx0 + 44, ly0 + 47), fill=AMBER, width=3)
    draw.text((lx0 + 52, ly0 + 40), "Remote confirmed frame", fill=AMBER, font=f_mono)
    draw.line((lx0 + 32, ly0 + 61, lx0 + 32, ly0 + 75), fill=CORAL, width=5)
    draw.text((lx0 + 52, ly0 + 62), "Rollback re-sim span", fill=CORAL, font=f_mono)
    draw.ellipse((lx0 + 28, ly0 + 84, lx0 + 36, ly0 + 92), fill=(255, 235, 90), outline=CORAL)
    draw.text((lx0 + 52, ly0 + 83), "Misprediction restore point", fill=(255, 235, 90), font=f_mono)

    # --- RIGHT PANEL: Input Delay Sweep (80 ms vs 140 ms RTT) ---
    draw.text((right_box[0] + 16, right_box[1] + 12), "Sweep (240 Frames): Re-Sim Work & Max Visual Snap vs Input Delay", fill=TEXT, font=f_sub)
    rx0, ry0, rx1, ry1 = right_box[0] + 58, right_box[1] + 44, right_box[2] - 72, right_box[3] - 48
    draw.rectangle((rx0, ry0, rx1, ry1), fill=PLOT_BG, outline=BORDER, width=1)

    s80 = data["sweep"]["80"]
    s140 = data["sweep"]["140"]

    resim_max = 360.0
    snap_max = 2.6

    def y_resim(val):
        return ry1 - (val / resim_max) * (ry1 - ry0)

    def y_snap(val):
        return ry1 - (val / snap_max) * (ry1 - ry0)

    # Grid + dual Y axes
    for gy in [0, 60, 120, 180, 240, 300, 360]:
        py = y_resim(gy)
        draw.line((rx0, py, rx1, py), fill=GRID, width=1)
        draw.text((rx0 - 34, py - 6), f"{gy:3d}", fill=MUTED, font=f_mono)
    for gs in [0.0, 0.5, 1.0, 1.5, 2.0, 2.5]:
        py = y_snap(gs)
        draw.text((rx1 + 8, py - 6), f"{gs:.1f}", fill=CORAL, font=f_mono)

    draw.text((right_box[0] + 14, ry0 - 16), "Re-sim", fill=CYAN, font=f_tiny)
    draw.text((rx1 + 8, ry0 - 16), "Snap (u)", fill=CORAL, font=f_tiny)
    draw.text(((rx0 + rx1) // 2 - 64, ry1 + 26), "Input Delay (frames @ 60 Hz)", fill=MUTED, font=f_label)

    # X slot centers for delay = 0, 1, 2, 3
    n_groups = 4
    slot_w = (rx1 - rx0) / n_groups
    bar_w = 34
    gap = 8

    snap80_pts = []
    snap140_pts = []

    for i in range(n_groups):
        cx = rx0 + (i + 0.5) * slot_w
        d_val = s80[i]["delay"]
        draw.text((cx - 18, ry1 + 6), f"d = {d_val}", fill=TEXT, font=f_mono)

        # 80 ms RTT bar (cyan) - place value label inside top of tall bars so snap lines never cross labels
        v80 = s80[i]["resimFrames"]
        b80_x0 = cx - gap / 2 - bar_w
        b80_x1 = cx - gap / 2
        b80_y = y_resim(v80)
        if v80 > 0:
            draw.rounded_rectangle((b80_x0, b80_y, b80_x1, ry1), radius=3, fill=(32, 130, 168), outline=CYAN, width=1)
        lbl80 = f"{v80}"
        lbl80_x = b80_x0 + (bar_w - len(lbl80) * 6.5) * 0.5
        if (ry1 - b80_y) >= 24:
            draw.text((lbl80_x, b80_y + 7), lbl80, fill=TEXT, font=f_tiny)
        else:
            draw.text((lbl80_x, ry1 - 16), lbl80, fill=CYAN, font=f_tiny)

        # 140 ms RTT bar (amber)
        v140 = s140[i]["resimFrames"]
        b140_x0 = cx + gap / 2
        b140_x1 = cx + gap / 2 + bar_w
        b140_y = y_resim(v140)
        if v140 > 0:
            draw.rounded_rectangle((b140_x0, b140_y, b140_x1, ry1), radius=3, fill=(166, 114, 28), outline=AMBER, width=1)
        lbl140 = f"{v140}"
        lbl140_x = b140_x0 + (bar_w - len(lbl140) * 6.5) * 0.5
        if (ry1 - b140_y) >= 24:
            draw.text((lbl140_x, b140_y + 7), lbl140, fill=TEXT, font=f_tiny)
        else:
            draw.text((lbl140_x, ry1 - 16), lbl140, fill=AMBER, font=f_tiny)

        snap80_pts.append((cx, y_snap(s80[i]["maxSnap"])))
        snap140_pts.append((cx, y_snap(s140[i]["maxSnap"])))

    # Overlaid Max Visual Snap lines
    for i in range(len(snap80_pts) - 1):
        draw_dashed_segment(draw, snap80_pts[i], snap80_pts[i + 1], fill=GREEN, width=3, dash=7, gap=4)
    draw.line(snap140_pts, fill=CORAL, width=3)

    for pt, row in zip(snap80_pts, s80):
        draw.ellipse((pt[0] - 5, pt[1] - 5, pt[0] + 5, pt[1] + 5), fill=GREEN, outline=(14, 19, 30), width=1)
    for pt, row in zip(snap140_pts, s140):
        draw.ellipse((pt[0] - 5, pt[1] - 5, pt[0] + 5, pt[1] + 5), fill=CORAL, outline=(14, 19, 30), width=1)

    # Right Legend (top-right in open area above delay=2,3 bars)
    leg_x0, leg_y0, leg_x1, leg_y1 = rx1 - 246, ry0 + 10, rx1 - 10, ry0 + 108
    draw.rounded_rectangle((leg_x0, leg_y0, leg_x1, leg_y1), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.rectangle((leg_x0 + 12, leg_y0 + 15, leg_x0 + 26, leg_y0 + 27), fill=(32, 130, 168), outline=CYAN)
    draw.text((leg_x0 + 34, leg_y0 + 14), "Re-sim frames (80 ms RTT)", fill=CYAN, font=f_tiny)
    draw.rectangle((leg_x0 + 12, leg_y0 + 37, leg_x0 + 26, leg_y0 + 49), fill=(166, 114, 28), outline=AMBER)
    draw.text((leg_x0 + 34, leg_y0 + 36), "Re-sim frames (140 ms RTT)", fill=AMBER, font=f_tiny)
    draw.line((leg_x0 + 10, leg_y0 + 64, leg_x0 + 28, leg_y0 + 64), fill=GREEN, width=3)
    draw.text((leg_x0 + 34, leg_y0 + 57), "Max snap u (80 ms RTT)", fill=GREEN, font=f_tiny)
    draw.line((leg_x0 + 10, leg_y0 + 86, leg_x0 + 28, leg_y0 + 86), fill=CORAL, width=3)
    draw.text((leg_x0 + 34, leg_y0 + 79), "Max snap u (140 ms RTT)", fill=CORAL, font=f_tiny)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "rollback.png")
    img.save(out_path, format="PNG", optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    render()
