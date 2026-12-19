#!/usr/bin/env python3
"""Render media/damage-ehp.png from exact Swift --dump output."""
import json
import os
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.join(HERE, "media")
OUT_PATH = os.path.join(OUT_DIR, "damage-ehp.png")


def load_font(size, bold=False):
    candidates = [
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
        "/Library/Fonts/Arial.ttf",
    ]
    for path in candidates:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size=size)
            except OSError:
                pass
    return ImageFont.load_default()


def fetch_swift_data():
    with tempfile.TemporaryDirectory() as td:
        exe = os.path.join(td, "dmg_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(HERE, "DamageFormula.swift"),
            os.path.join(HERE, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def draw_panel(draw, box, title, x_vals, series, x_label, y_label, y_min, y_max, y_ticks, x_ticks, font_t, font_s, font_xs, callout=None, legend_pos="top_left"):
    x0, y0, x1, y1 = box
    # Panel background
    draw.rounded_rectangle(box, radius=10, fill=(22, 27, 36), outline=(55, 65, 81), width=1)
    draw.text((x0 + 18, y0 + 14), title, fill=(238, 242, 247), font=font_t)

    # Plot area
    px0 = x0 + 68
    py0 = y0 + 52
    px1 = x1 - 24
    py1 = y1 - 54
    draw.rectangle((px0, py0, px1, py1), fill=(15, 19, 26), outline=(55, 65, 81), width=1)

    x_min, x_max = float(x_vals[0]), float(x_vals[-1])

    def to_px(xv, yv):
        tx = (xv - x_min) / (x_max - x_min)
        ty = (yv - y_min) / (y_max - y_min)
        ty = max(0.0, min(1.0, ty))
        return (px0 + tx * (px1 - px0), py1 - ty * (py1 - py0))

    # Horizontal grid + y labels
    for yt in y_ticks:
        _, py = to_px(x_min, yt)
        draw.line([(px0, py), (px1, py)], fill=(35, 43, 56), width=1)
        lbl = f"{yt:.0f}%" if "%" in y_label else f"{yt:.0f}x"
        bbox = draw.textbbox((0, 0), lbl, font=font_xs)
        tw = bbox[2] - bbox[0]
        th = bbox[3] - bbox[1]
        draw.text((px0 - tw - 8, py - th / 2 - 1), lbl, fill=(165, 177, 194), font=font_xs)

    # Vertical grid + x labels
    for xt in x_ticks:
        px, _ = to_px(xt, y_min)
        draw.line([(px, py0), (px, py1)], fill=(35, 43, 56), width=1)
        lbl = f"{int(xt)}"
        bbox = draw.textbbox((0, 0), lbl, font=font_xs)
        tw = bbox[2] - bbox[0]
        draw.text((px - tw / 2, py1 + 8), lbl, fill=(165, 177, 194), font=font_xs)

    # Axis titles
    xb = draw.textbbox((0, 0), x_label, font=font_s)
    draw.text(((px0 + px1) / 2 - (xb[2] - xb[0]) / 2, py1 + 28), x_label, fill=(203, 213, 225), font=font_s)
    draw.text((x0 + 16, py0 - 20), y_label, fill=(165, 177, 194), font=font_xs)

    # Curves
    for name, ys, color, dashed in series:
        pts = []
        for xv, yv in zip(x_vals, ys):
            if yv <= y_max * 1.01:
                pts.append(to_px(xv, min(yv, y_max)))
        if len(pts) < 2:
            continue
        if dashed:
            for i in range(0, len(pts) - 1, 2):
                draw.line([pts[i], pts[i + 1]], fill=color, width=3)
        else:
            draw.line(pts, fill=color, width=3)

    # Callout annotation if provided
    if callout:
        cx_v, cy_v, text_lines, anchor_dx, anchor_dy, col = callout
        px, py = to_px(cx_v, cy_v)
        tx = px + anchor_dx
        ty = py + anchor_dy
        max_tw = max(draw.textbbox((0, 0), line, font=font_xs)[2] for line in text_lines)
        total_th = len(text_lines) * 15
        if anchor_dx < 0 and anchor_dy < 0:
            # Label is above-left of dot: connect cleanly to bottom-center of label without crossing text
            end_pt = (tx + max_tw * 0.55, ty + total_th + 3)
        elif anchor_dx >= 0:
            # Label is to the right of dot: connect cleanly to left-middle of label
            end_pt = (tx - 3, ty + total_th * 0.5)
        else:
            end_pt = (tx + max_tw + 6, ty + total_th * 0.5)
        draw.line([(px, py), end_pt], fill=col, width=1)
        draw.ellipse((px - 5, py - 5, px + 5, py + 5), fill=col, outline=(255, 255, 255), width=1)
        for idx, line in enumerate(text_lines):
            draw.text((tx + 4, ty + idx * 15), line, fill=col, font=font_xs)

    # Legend box sized dynamically from longest text label with >= 14 px right padding
    max_leg_tw = max(draw.textbbox((0, 0), name, font=font_xs)[2] for name, _, _, _ in series)
    leg_w = max(198, max_leg_tw + 54)
    leg_h = 12 + len(series) * 20
    if legend_pos == "bottom_right":
        leg_x = px1 - leg_w - 12
        leg_y = py1 - leg_h - 10
    else:
        leg_x = px0 + 12
        leg_y = py0 + 10
    draw.rounded_rectangle((leg_x, leg_y, leg_x + leg_w, leg_y + leg_h), radius=6, fill=(20, 25, 34), outline=(55, 65, 81), width=1)
    for i, (name, _, color, dashed) in enumerate(series):
        ly = leg_y + 10 + i * 20
        if dashed:
            draw.line([(leg_x + 10, ly + 6), (leg_x + 18, ly + 6)], fill=color, width=3)
            draw.line([(leg_x + 22, ly + 6), (leg_x + 30, ly + 6)], fill=color, width=3)
        else:
            draw.line([(leg_x + 10, ly + 6), (leg_x + 30, ly + 6)], fill=color, width=3)
        draw.text((leg_x + 38, ly - 1), name, fill=(226, 232, 240), font=font_xs)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    data = fetch_swift_data()
    armor = np.array(data["armor"], dtype=float)

    W, H = 1200, 560
    img = Image.new("RGB", (W, H), (13, 17, 23))
    draw = ImageDraw.Draw(img)

    font_h1 = load_font(22, bold=True)
    font_sub = load_font(14, bold=False)
    font_t = load_font(16, bold=True)
    font_s = load_font(13, bold=True)
    font_xs = load_font(12, bold=False)

    draw.text((28, 18), "Hyperbolic Armor vs Naive Linear % Reduction", fill=(248, 250, 252), font=font_h1)
    draw.text((28, 46), "Hyperbolic mitigation = armor / (armor + K) produces strictly linear EHP (+100% per +K armor); linear %DR explodes near cap.", fill=(148, 163, 184), font=font_sub)

    c50 = (56, 189, 248)    # sky blue
    c100 = (52, 211, 153)   # emerald
    c200 = (251, 191, 36)   # amber
    clin = (248, 113, 113)  # coral red

    left_series = [
        ("Hyperbolic K=50", data["dr_k50"], c50, False),
        ("Hyperbolic K=100", data["dr_k100"], c100, False),
        ("Hyperbolic K=200", data["dr_k200"], c200, False),
        ("Linear 0.45%/pt (cap 95%)", data["dr_linear"], clin, True),
    ]
    draw_panel(
        draw,
        (24, 78, 588, 536),
        "Damage Reduction (%) vs Armor",
        armor,
        left_series,
        "Effective Armor",
        "DR (%)",
        0.0, 100.0,
        [0, 25, 50, 75, 100],
        [0, 100, 200, 300, 400],
        font_t, font_s, font_xs,
        callout=(100.0, 50.0, ["Armor = K = 100", "Exact 50% DR"], -104, -135, c100),
        legend_pos="bottom_right",
    )

    right_series = [
        ("Hyperbolic K=50 (+2x/100)", data["ehp_k50"], c50, False),
        ("Hyperbolic K=100 (+1x/100)", data["ehp_k100"], c100, False),
        ("Hyperbolic K=200 (+0.5x/100)", data["ehp_k200"], c200, False),
        ("Linear %DR (explodes!)", data["ehp_linear"], clin, True),
    ]
    draw_panel(
        draw,
        (612, 78, 1176, 536),
        "Effective HP Multiplier vs Armor",
        armor,
        right_series,
        "Effective Armor",
        "EHP (x)",
        0.0, 20.0,
        [0, 5, 10, 15, 20],
        [0, 100, 200, 300, 400],
        font_t, font_s, font_xs,
        callout=(200.0, 10.0, ["Linear hits 10x at 200,", "20x at 211 (cliff!)"], 24, -26, clin),
        legend_pos="top_left",
    )

    img.save(OUT_PATH, format="PNG", optimize=True)
    kb = os.path.getsize(OUT_PATH) / 1024.0
    print(f"wrote {OUT_PATH} ({kb:.1f} KB)")


if __name__ == "__main__":
    main()
