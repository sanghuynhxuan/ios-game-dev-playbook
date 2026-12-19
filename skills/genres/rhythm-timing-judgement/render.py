#!/usr/bin/env python3
"""Generates media/rhythm.png from RhythmJudgement.swift + main.swift --dump."""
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
        exe = os.path.join(td, "rhythm_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swifts, "-o", exe],
            check=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout)


def render():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = run_swift_dump(skill_dir)

    W, H = 1220, 560
    BG = (14, 19, 29)
    PANEL = (20, 27, 41)
    PLOT_BG = (15, 20, 31)
    BORDER = (56, 70, 96)
    TEXT = (234, 240, 250)
    MUTED = (148, 163, 184)

    C_MARV = (56, 204, 242)   # cyan
    C_PERF = (74, 222, 128)   # green
    C_GREAT = (250, 204, 21)  # gold
    C_GOOD = (251, 146, 60)   # orange
    C_MISS = (244, 92, 118)   # coral

    img = Image.new("RGBA", (W, H), BG + (255,))
    draw = ImageDraw.Draw(img)

    f_title = load_font(22)
    f_sub = load_font(14)
    f_label = load_font(13)
    f_mono = load_font(12, mono=True)
    f_small = load_font(11, mono=True)

    uncal = data["uncalibrated"]
    cal = data["calibrated"]
    win = data["windows"]

    draw.text((28, 16), "Rhythm Timing Judgement: Signed Error Windows & Trimmed-Mean Calibration", fill=TEXT, font=f_title)
    draw.text(
        (28, 45),
        f"True latency: +{data['trueLatencyMs']:.0f}ms  |  Recovered offset: +{data['estimatedOffsetMs']:.2f}ms  |  "
        f"Uncalibrated: {uncal['accuracy']:.1f}% ({uncal['grade']}) -> Calibrated: {cal['accuracy']:.1f}% ({cal['grade']})",
        fill=MUTED,
        font=f_sub,
    )

    left_box = (28, 76, 600, 536)
    right_box = (620, 76, W - 28, 536)
    for box in (left_box, right_box):
        draw.rounded_rectangle(box, radius=10, fill=PANEL, outline=BORDER, width=1)

    x_min, x_max = -155.0, 155.0
    bin_edges = np.linspace(-150.0, 150.0, 31)  # 10ms bins
    cal_errs = np.array(cal["errors"], dtype=float)
    uncal_errs = np.array(uncal["errors"], dtype=float)
    cal_hist, _ = np.histogram(cal_errs, bins=bin_edges)
    uncal_hist, _ = np.histogram(uncal_errs, bins=bin_edges)
    y_max = float(max(cal_hist.max(), uncal_hist.max())) * 1.28

    def draw_timing_bands(overlay_draw, px0, py0, px1, py1):
        def tx(ms):
            return px0 + (ms - x_min) / (x_max - x_min) * (px1 - px0)

        # Draw from outer (miss) inward to inner (marvelous)
        bands = [
            (-155.0, -win["good"], C_MISS, 28),
            (win["good"], 155.0, C_MISS, 28),
            (-win["good"], -win["great"], C_GOOD, 30),
            (win["great"], win["good"], C_GOOD, 30),
            (-win["great"], -win["perfect"], C_GREAT, 30),
            (win["perfect"], win["great"], C_GREAT, 30),
            (-win["perfect"], -win["marvelous"], C_PERF, 34),
            (win["marvelous"], win["perfect"], C_PERF, 34),
            (-win["marvelous"], win["marvelous"], C_MARV, 44),
        ]
        for a, b, col, alpha in bands:
            overlay_draw.rectangle((tx(a), py0, tx(b), py1), fill=col + (alpha,))

    # --- LEFT PANEL: Calibrated Signed Error Histogram over Timing Window Bands ---
    draw.text((left_box[0] + 16, left_box[1] + 12), "Calibrated Signed Error Histogram over Judgement Bands", fill=TEXT, font=f_sub)
    lx0, ly0, lx1, ly1 = left_box[0] + 54, left_box[1] + 46, left_box[2] - 20, left_box[3] - 72
    draw.rectangle((lx0, ly0, lx1, ly1), fill=PLOT_BG, outline=BORDER, width=1)

    overlay = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    odraw = ImageDraw.Draw(overlay)
    draw_timing_bands(odraw, lx0 + 1, ly0 + 1, lx1 - 1, ly1 - 1)

    def lx(ms):
        return lx0 + (ms - x_min) / (x_max - x_min) * (lx1 - lx0)

    def ly(cnt):
        return ly1 - (cnt / y_max) * (ly1 - ly0)

    # Right panel top sub-plot bands (uncalibrated vs calibrated overlay)
    rx0, ry0, rx1, ry1 = right_box[0] + 54, right_box[1] + 46, right_box[2] - 20, right_box[1] + 272
    draw.rectangle((rx0, ry0, rx1, ry1), fill=PLOT_BG, outline=BORDER, width=1)
    draw_timing_bands(odraw, rx0 + 1, ry0 + 1, rx1 - 1, ry1 - 1)

    img = Image.alpha_composite(img, overlay)
    draw = ImageDraw.Draw(img)

    # Grid & zero-line on Left Panel
    for ytick in range(0, int(y_max) + 1, 15):
        py = ly(ytick)
        if py >= ly0:
            draw.line((lx0, py, lx1, py), fill=(36, 46, 68), width=1)
            draw.text((lx0 - 30, py - 6), f"{ytick:2d}", fill=MUTED, font=f_small)

    for b_ms in (-135, -90, -45, -22, 0, 22, 45, 90, 135):
        px = lx(b_ms)
        col = (220, 232, 248) if b_ms == 0 else (72, 88, 118)
        draw.line((px, ly0, px, ly1), fill=col, width=2 if b_ms == 0 else 1)

    # Histogram bars (calibrated) colored by bin center judgement
    for i in range(len(cal_hist)):
        cnt = int(cal_hist[i])
        if cnt == 0:
            continue
        b0, b1 = bin_edges[i], bin_edges[i + 1]
        mid = abs(0.5 * (b0 + b1))
        if mid <= win["marvelous"]:
            col = C_MARV
        elif mid <= win["perfect"]:
            col = C_PERF
        elif mid <= win["great"]:
            col = C_GREAT
        elif mid <= win["good"]:
            col = C_GOOD
        else:
            col = C_MISS
        draw.rectangle((lx(b0) + 1, ly(cnt), lx(b1) - 1, ly1 - 1), fill=col, outline=(18, 24, 36), width=1)

    # X axis tick labels on Left Panel
    for tick in (-135, -90, -45, 0, 45, 90, 135):
        lbl = f"{tick:+d}" if tick != 0 else "0"
        draw.text((lx(tick) - 12, ly1 + 6), lbl, fill=MUTED, font=f_small)
    draw.text((lx0 + 8, ly1 + 24), "<- EARLY (ms)", fill=C_MARV, font=f_small)
    draw.text(((lx0 + lx1) // 2 - 44, ly1 + 24), "Signed Error (ms)", fill=MUTED, font=f_small)
    draw.text((lx1 - 88, ly1 + 24), "LATE (ms) ->", fill=C_GOOD, font=f_small)

    # Left panel band legend at bottom
    bleg_y = ly1 + 48
    bleg = [
        ("Marv +/-22", C_MARV),
        ("Perf +/-45", C_PERF),
        ("Great +/-90", C_GREAT),
        ("Good +/-135", C_GOOD),
        ("Miss >135", C_MISS),
    ]
    cx = left_box[0] + 24
    for lbl, col in bleg:
        draw.rectangle((cx, bleg_y - 4, cx + 10, bleg_y + 6), fill=col)
        draw.text((cx + 14, bleg_y - 6), lbl, fill=TEXT, font=f_small)
        cx += 14 + len(lbl) * 7 + 12

    # --- RIGHT PANEL: Uncalibrated Biased vs Calibrated Centered Comparison ---
    draw.text((right_box[0] + 16, right_box[1] + 12), "Uncalibrated (+40.9ms Bias) vs Calibrated (-2.0ms Centered)", fill=TEXT, font=f_sub)

    def rx(ms):
        return rx0 + (ms - x_min) / (x_max - x_min) * (rx1 - rx0)

    def ry(cnt):
        return ry1 - (cnt / y_max) * (ry1 - ry0)

    for ytick in range(0, int(y_max) + 1, 15):
        py = ry(ytick)
        if py >= ry0:
            draw.line((rx0, py, rx1, py), fill=(36, 46, 68), width=1)
            draw.text((rx0 - 30, py - 6), f"{ytick:2d}", fill=MUTED, font=f_small)

    draw.line((rx(0), ry0, rx(0), ry1), fill=(220, 232, 248), width=2)

    # Draw uncalibrated (coral outline/translucent fill) and calibrated (cyan stepped curve)
    ov2 = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    od2 = ImageDraw.Draw(ov2)
    for i in range(len(uncal_hist)):
        b0, b1 = bin_edges[i], bin_edges[i + 1]
        if uncal_hist[i] > 0:
            od2.rectangle((rx(b0) + 1, ry(int(uncal_hist[i])), rx(b1) - 1, ry1 - 1), fill=C_MISS + (135,), outline=C_MISS + (230,), width=1)
        if cal_hist[i] > 0:
            od2.rectangle((rx(b0) + 2, ry(int(cal_hist[i])), rx(b1) - 2, ry1 - 1), fill=C_MARV + (145,), outline=C_MARV + (255,), width=1)
    img = Image.alpha_composite(img, ov2)
    draw = ImageDraw.Draw(img)

    # Mean vertical dashed lines
    um_x = rx(uncal["meanError"])
    cm_x = rx(cal["meanError"])
    for yy in range(ry0 + 2, ry1 - 2, 8):
        draw.line((um_x, yy, um_x, min(ry1 - 2, yy + 4)), fill=C_MISS, width=2)
        draw.line((cm_x, yy, cm_x, min(ry1 - 2, yy + 4)), fill=C_MARV, width=2)

    for tick in (-135, -90, -45, 0, 45, 90, 135):
        lbl = f"{tick:+d}" if tick != 0 else "0"
        draw.text((rx(tick) - 12, ry1 + 5), lbl, fill=MUTED, font=f_small)

    # Compact legend top-left of right chart
    draw.rounded_rectangle((rx0 + 10, ry0 + 10, rx0 + 252, ry0 + 60), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.rectangle((rx0 + 20, ry0 + 20, rx0 + 32, ry0 + 30), fill=C_MISS)
    draw.text((rx0 + 40, ry0 + 18), f"Uncalibrated (mean {uncal['meanError']:+.1f}ms)", fill=TEXT, font=f_small)
    draw.rectangle((rx0 + 20, ry0 + 40, rx0 + 32, ry0 + 50), fill=C_MARV)
    draw.text((rx0 + 40, ry0 + 38), f"Calibrated (mean {cal['meanError']:+.1f}ms)", fill=TEXT, font=f_small)

    # Bottom sub-panel on Right: Judgement bucket comparison (Uncal vs Cal)
    by0 = ry1 + 30
    by1 = right_box[3] - 18
    draw.rounded_rectangle((right_box[0] + 16, by0, right_box[2] - 16, by1), radius=8, fill=PLOT_BG, outline=BORDER, width=1)
    draw.text((right_box[0] + 28, by0 + 10), "Judgement Breakdown (186 total judgements: 160 heads + 26 hold tails)", fill=TEXT, font=f_mono)

    buckets = [
        ("Marvelous", "marvelous", C_MARV),
        ("Perfect", "perfect", C_PERF),
        ("Great", "great", C_GREAT),
        ("Good", "good", C_GOOD),
        ("Miss", "miss", C_MISS),
    ]
    col_w = (right_box[2] - right_box[0] - 56) / len(buckets)
    for idx, (label, key, col) in enumerate(buckets):
        bx = right_box[0] + 28 + idx * col_w
        u_cnt = uncal["counts"][key]
        c_cnt = cal["counts"][key]
        draw.text((bx, by0 + 36), label, fill=col, font=f_mono)
        draw.text((bx, by0 + 58), f"Uncal: {u_cnt:3d}", fill=MUTED, font=f_small)
        draw.text((bx, by0 + 78), f"Calib: {c_cnt:3d}", fill=TEXT, font=f_small)

    draw.line((right_box[0] + 28, by1 - 32, right_box[2] - 28, by1 - 32), fill=(36, 46, 68), width=1)
    draw.text(
        (right_box[0] + 28, by1 - 24),
        f"Score: {uncal['score']:,} ({uncal['grade']}) -> {cal['score']:,} ({cal['grade']})   |   Max Combo: {uncal['maxCombo']} -> {cal['maxCombo']}",
        fill=C_PERF,
        font=f_small,
    )

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "rhythm.png")
    img.convert("RGB").save(out_path, format="PNG", optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    render()
