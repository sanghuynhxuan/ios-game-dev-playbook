#!/usr/bin/env python3
"""Render media/rubber-band.png from RubberBand.swift --dump output."""
import json
import os
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))


def load_font(size, bold=False):
    candidates = [
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
        "/System/Library/Fonts/Menlo.ttc",
    ]
    for path in candidates:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size)
            except OSError:
                pass
    return ImageFont.load_default()


def run_swift_dump():
    with tempfile.TemporaryDirectory() as td:
        exe = os.path.join(td, "racing_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(HERE, "RubberBand.swift"),
            os.path.join(HERE, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def draw_dashed_line(draw, p0, p1, color, width=1, dash=7, gap=5):
    x0, y0 = p0
    x1, y1 = p1
    dx, dy = x1 - x0, y1 - y0
    dist = (dx * dx + dy * dy) ** 0.5
    if dist < 1e-3:
        return
    ux, uy = dx / dist, dy / dist
    d = 0.0
    while d < dist:
        d2 = min(dist, d + dash)
        draw.line([(x0 + ux * d, y0 + uy * d), (x0 + ux * d2, y0 + uy * d2)], fill=color, width=width)
        d += dash + gap


def draw_polyline(draw, pts, color, width=3, dashed=False):
    if len(pts) < 2:
        return
    if not dashed:
        draw.line(pts, fill=color, width=width)
    else:
        for i in range(0, len(pts) - 1, 2):
            draw.line([pts[i], pts[i + 1]], fill=color, width=width)


def main():
    data = run_swift_dump()
    curve = data["curve"]
    races = data["races"]

    img_w = 1040
    img_h = 584
    img = Image.new("RGB", (img_w, img_h), (15, 23, 42))
    draw = ImageDraw.Draw(img)

    f_title = load_font(21, bold=True)
    f_sub = load_font(13, bold=False)
    f_head = load_font(15, bold=True)
    f_axis = load_font(11, bold=False)
    f_tiny = load_font(10, bold=False)

    draw.text((28, 16), "Racing AI Rubber-Banding: Bounded Rails, Deadband & Final-Lap Taper", fill=(241, 245, 249), font=f_title)
    draw.text(
        (28, 45),
        "Smoothstep pace rails [0.90x .. 1.08x] with +/-5m natural deadband and boost fade to 1.0x on the final stretch",
        fill=(148, 163, 184),
        font=f_sub,
    )

    # ---------------- PANEL 1 (Left): Multiplier vs Gap ----------------
    lx0, ly0, lx1, ly1 = 74, 124, 496, 438
    draw.text((lx0 - 18, 78), "1. AI Pace Multiplier vs Signed Gap (AI - Player)", fill=(248, 250, 252), font=f_head)
    draw.rectangle([lx0, ly0, lx1, ly1], fill=(17, 26, 46), outline=(51, 65, 85), width=1)

    gx_min, gx_max = -80.0, 80.0
    gy_min, gy_max = 0.84, 1.24

    def map_l(gap, mult):
        px = lx0 + (gap - gx_min) / (gx_max - gx_min) * (lx1 - lx0)
        py = ly1 - (mult - gy_min) / (gy_max - gy_min) * (ly1 - ly0)
        return (px, max(ly0 + 1, min(ly1 - 1, py)))

    # Shaded deadband [-5, +5]
    db = data["deadband"]
    db_x0 = map_l(-db, 1.0)[0]
    db_x1 = map_l(db, 1.0)[0]
    db_cx = (db_x0 + db_x1) / 2.0
    draw.rectangle([db_x0, ly0 + 1, db_x1, ly1 - 1], fill=(30, 58, 95))

    # Horizontal grid + rails
    for m_val in [0.85, 0.90, 0.95, 1.00, 1.05, 1.08, 1.15, 1.20]:
        py = map_l(0, m_val)[1]
        is_rail = abs(m_val - 0.90) < 1e-3 or abs(m_val - 1.08) < 1e-3
        is_unit = abs(m_val - 1.00) < 1e-3
        if is_rail:
            draw_dashed_line(draw, (lx0, py), (lx1, py), (250, 204, 21), width=1, dash=5, gap=4)
            draw.text((lx0 - 44, py - 6), f"{m_val:.2f}x", fill=(253, 224, 71), font=f_axis)
        elif is_unit:
            draw.line([(lx0, py), (lx1, py)], fill=(100, 116, 139), width=1)
            draw.text((lx0 - 44, py - 6), "1.00x", fill=(226, 232, 240), font=f_axis)
        else:
            draw.line([(lx0, py), (lx1, py)], fill=(28, 39, 62), width=1)
            if abs(m_val - 1.05) > 1e-3:
                draw.text((lx0 - 44, py - 6), f"{m_val:.2f}x", fill=(100, 116, 139), font=f_axis)

    # Vertical grid
    for g_val in [-80, -40, 0, 40, 80]:
        px = map_l(g_val, 1.0)[0]
        draw.line([(px, ly0), (px, ly1)], fill=(30, 41, 59), width=1)
        lbl = f"{g_val:+d}m" if g_val != 0 else "0m"
        draw.text((px - 14, ly1 + 6), lbl, fill=(148, 163, 184), font=f_axis)

    draw.text((lx0 + 6, ly1 + 24), "<- AI Trailing (boost)", fill=(148, 163, 184), font=f_tiny)
    draw.text((lx1 - 122, ly1 + 24), "AI Leading (slow) ->", fill=(148, 163, 184), font=f_tiny)

    # Deadband label cleanly above the top plot border centered over 0m (zero collision with legend or curves)
    db_lbl = "+/-5m deadband"
    dbb = draw.textbbox((0, 0), db_lbl, font=f_tiny)
    dbw = dbb[2] - dbb[0]
    draw.text((db_cx - dbw / 2.0, ly0 - 16), db_lbl, fill=(125, 211, 252), font=f_tiny)

    # Curves
    pts_uncapped = [map_l(p["gap"], p["uncapped"]) for p in curve if gy_min <= p["uncapped"] <= gy_max]
    pts_normal = [map_l(p["gap"], p["fairNormal"]) for p in curve]
    pts_finish = [map_l(p["gap"], p["fairFinish"]) for p in curve]

    draw_polyline(draw, pts_uncapped, (248, 113, 113), width=2, dashed=True)
    draw_polyline(draw, pts_finish, (52, 211, 153), width=2)
    draw_polyline(draw, pts_normal, (56, 189, 248), width=3)

    # Left Legend box cleanly below Panel 1 x-axis caption (zero overlap with plot or deadband)
    leg_x0, leg_y0, leg_x1, leg_y1 = lx0, 488, lx1, 540
    draw.rectangle([leg_x0, leg_y0, leg_x1, leg_y1], fill=(20, 30, 52), outline=(51, 65, 85))
    draw.line([(leg_x0 + 10, leg_y0 + 16), (leg_x0 + 28, leg_y0 + 16)], fill=(56, 189, 248), width=3)
    draw.text((leg_x0 + 34, leg_y0 + 10), "Bounded Fair (laps 1-2)", fill=(226, 232, 240), font=f_tiny)
    draw.line([(leg_x0 + 218, leg_y0 + 16), (leg_x0 + 236, leg_y0 + 16)], fill=(52, 211, 153), width=2)
    draw.text((leg_x0 + 242, leg_y0 + 10), "Final Stretch (>=95%)", fill=(167, 243, 208), font=f_tiny)
    draw_dashed_line(draw, (leg_x0 + 10, leg_y0 + 36), (leg_x0 + 28, leg_y0 + 36), (248, 113, 113), width=2, dash=4, gap=3)
    draw.text((leg_x0 + 34, leg_y0 + 30), "Uncapped Aggressive", fill=(254, 202, 202), font=f_tiny)
    draw_dashed_line(draw, (leg_x0 + 218, leg_y0 + 36), (leg_x0 + 236, leg_y0 + 36), (250, 204, 21), width=1, dash=4, gap=3)
    draw.text((leg_x0 + 242, leg_y0 + 30), "Min/Max Rails (0.90x / 1.08x)", fill=(253, 224, 71), font=f_tiny)

    # ---------------- PANEL 2 (Right): Gap over Race Progress ----------------
    rx0, ry0, rx1, ry1 = 584, 124, 1012, 438
    draw.text((rx0 - 18, 78), "2. Gap Over 3-Lap Race (Skilled Player 62.5 vs AI 60 m/s)", fill=(248, 250, 252), font=f_head)
    draw.rectangle([rx0, ry0, rx1, ry1], fill=(17, 26, 46), outline=(51, 65, 85), width=1)

    all_gaps = [pt["gap"] for r in races for pt in r["series"]]
    ry_min = min(-150.0, min(all_gaps) - 10.0)
    ry_max = max(25.0, max(all_gaps) + 15.0)

    def map_r(prog, gap):
        px = rx0 + prog * (rx1 - rx0)
        py = ry1 - (gap - ry_min) / (ry_max - ry_min) * (ry1 - ry0)
        return (px, max(ry0 + 1, min(ry1 - 1, py)))

    # Shaded final-lap taper zone [0.85 .. 1.00]
    tx0 = map_r(data["taperStart"], 0)[0]
    tx_zero = map_r(data["taperZero"], 0)[0]
    draw.rectangle([tx0, ry0 + 1, tx_zero, ry1 - 1], fill=(24, 52, 54))
    draw.rectangle([tx_zero, ry0 + 1, rx1 - 1, ry1 - 1], fill=(20, 62, 52))

    # Top-margin labels above plot box (completely clear of +20m gridline and legends)
    draw.text((tx0 + 2, ry0 - 16), "Taper", fill=(110, 231, 183), font=f_tiny)
    draw.text((tx_zero + 3, ry0 - 16), "Off", fill=(167, 243, 208), font=f_tiny)

    # Lap markers (33.3%, 66.7%) with labels cleanly above top plot border
    for lap_p, lbl in [(1.0 / 3.0, "Lap 2"), (2.0 / 3.0, "Lap 3")]:
        px = map_r(lap_p, 0)[0]
        draw_dashed_line(draw, (px, ry0), (px, ry1), (71, 85, 105), width=1, dash=5, gap=5)
        draw.text((px - 14, ry0 - 16), lbl, fill=(148, 163, 184), font=f_tiny)

    # Horizontal gap grid
    for g_val in [-140, -100, -60, -20, 0, 20]:
        if ry_min <= g_val <= ry_max:
            py = map_r(0, g_val)[1]
            col = (100, 116, 139) if g_val == 0 else (28, 39, 62)
            draw.line([(rx0, py), (rx1, py)], fill=col, width=1)
            lbl = f"{g_val:+d}m" if g_val != 0 else "0m"
            draw.text((rx0 - 44, py - 6), lbl, fill=(148, 163, 184), font=f_axis)

    for p_pct in [0, 25, 50, 75, 100]:
        px = map_r(p_pct / 100.0, 0)[0]
        draw.text((px - 12, ry1 + 6), f"{p_pct}%", fill=(148, 163, 184), font=f_axis)
    draw.text((rx0 + 82, ry1 + 24), "Normalized Race Progress (negative gap = player leads)", fill=(148, 163, 184), font=f_tiny)

    # Plot 3 race traces
    race_styles = [
        ((148, 163, 184), 2, True),   # No Rubber-Band
        ((248, 113, 113), 2, False),  # Uncapped Aggressive
        ((56, 189, 248), 3, False),   # Fair Bounded + Taper
    ]
    for r, (col, w_line, is_dash) in zip(races, race_styles):
        pts = [map_r(pt["progress"], pt["gap"]) for pt in r["series"]]
        draw_polyline(draw, pts, col, width=w_line, dashed=is_dash)

    # Right Legend box cleanly below Panel 2 x-axis caption (zero overlap with Lap 2 or curves)
    rlx0, rly0, rlx1, rly1 = rx0, 488, rx1, 540
    draw.rectangle([rlx0, rly0, rlx1, rly1], fill=(20, 30, 52), outline=(51, 65, 85))
    positions = [
        (rlx0 + 10, rly0 + 15),
        (rlx0 + 216, rly0 + 15),
        (rlx0 + 10, rly0 + 36),
    ]
    for (r, (col, w_line, is_dash)), (px_l, py_l) in zip(zip(races, race_styles), positions):
        if is_dash:
            draw_dashed_line(draw, (px_l, py_l), (px_l + 18, py_l), col, width=2, dash=4, gap=3)
        else:
            draw.line([(px_l, py_l), (px_l + 18, py_l)], fill=col, width=w_line)
        win_tag = "P1" if r["playerWon"] else "AI"
        txt = f"{r['label']} ({r['meanAbsGap']:.1f}m, {win_tag})"
        draw.text((px_l + 24, py_l - 6), txt, fill=(226, 232, 240), font=f_tiny)

    # Footer
    draw.text(
        (28, img_h - 24),
        "Generated from RubberBand.swift --dump (3-lap 3000m circuit, 60 Hz fixed timestep, early +25m launch & 88% corner wobble)",
        fill=(100, 116, 139),
        font=f_tiny,
    )

    out_dir = os.path.join(HERE, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "rubber-band.png")
    img.save(out_path, optimize=True)
    sz = os.path.getsize(out_path)
    print(f"wrote {out_path} ({sz // 1024} KB, {img_w}x{img_h})")


if __name__ == "__main__":
    main()
