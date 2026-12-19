#!/usr/bin/env python3
"""Render media/monte-carlo.png from balance-simulation-and-monte-carlo dump data."""
import json
import os
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def load_font(size, bold=False):
    candidates = (
        [
            "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
            "/System/Library/Fonts/HelveticaNeue.ttc",
            "/Library/Fonts/Arial Unicode.ttf",
        ]
        if bold
        else [
            "/System/Library/Fonts/Supplemental/Arial.ttf",
            "/System/Library/Fonts/HelveticaNeue.ttc",
            "/Library/Fonts/Arial Unicode.ttf",
        ]
    )
    for path in candidates:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size=size)
            except OSError:
                continue
    return ImageFont.load_default()


def text_size(draw, text, font):
    bbox = draw.textbbox((0, 0), text, font=font)
    return bbox[2] - bbox[0], bbox[3] - bbox[1]


def draw_dashed_hline(draw, x0, x1, y, color, dash=6, gap=4, width=1):
    x = x0
    while x < x1:
        x_end = min(x + dash, x1)
        draw.line([(x, y), (x_end, y)], fill=color, width=width)
        x += dash + gap


def draw_dashed_vline(draw, x, y0, y1, color, dash=5, gap=4, width=2):
    y = y0
    while y < y1:
        y_end = min(y + dash, y1)
        draw.line([(x, y), (x, y_end)], fill=color, width=width)
        y += dash + gap


def obtain_data(script_dir, dump_arg=None):
    if dump_arg and os.path.isfile(dump_arg):
        with open(dump_arg, "r", encoding="utf-8") as f:
            return json.load(f)

    with tempfile.TemporaryDirectory() as td:
        exe = os.path.join(td, "mc_bin")
        dump_path = os.path.join(td, "dump.json")
        swift_files = [
            os.path.join(script_dir, "BalanceMonteCarlo.swift"),
            os.path.join(script_dir, "main.swift"),
        ]
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5"] + swift_files + ["-o", exe],
            check=True,
        )
        subprocess.run([exe, "--dump", dump_path], check=True)
        with open(dump_path, "r", encoding="utf-8") as f:
            return json.load(f)


def render_chart(data, out_path):
    W, H = 1280, 620
    base = Image.new("RGBA", (W, H), (15, 23, 42, 255))
    overlay = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    draw = ImageDraw.Draw(base)
    odraw = ImageDraw.Draw(overlay)

    # Fonts
    f_title = load_font(22, bold=True)
    f_sub = load_font(13, bold=False)
    f_panel = load_font(16, bold=True)
    f_label = load_font(12, bold=False)
    f_label_b = load_font(12, bold=True)
    f_small = load_font(11, bold=False)
    f_small_b = load_font(11, bold=True)

    # Palette
    CARD = (30, 41, 59, 255)
    SUBCARD = (20, 30, 46, 255)
    BORDER = (51, 65, 85, 255)
    GRID = (45, 58, 78, 255)
    TXT = (248, 250, 252, 255)
    MUTED = (148, 163, 184, 255)
    CYAN = (56, 189, 248, 255)
    CYAN_FILL = (56, 189, 248, 115)
    EMERALD = (16, 185, 129, 255)
    EMERALD_LT = (52, 211, 153, 255)
    EMERALD_BAND = (16, 185, 129, 48)
    ROSE = (244, 63, 94, 255)
    ROSE_LT = (251, 113, 133, 255)
    ROSE_FILL = (244, 63, 94, 115)
    AMBER = (251, 191, 36, 255)

    # Header
    draw.text(
        (28, 16),
        "Monte Carlo Balance Simulation & Regression Gate",
        fill=TXT,
        font=f_title,
    )
    draw.text(
        (28, 44),
        "SplitMix64 Seeded Trials | Wilson Score 95% Confidence Intervals | Fixed-Timestep Boss Encounter (dt = 0.25 s)",
        fill=MUTED,
        font=f_sub,
    )

    # Panel cards
    left_box = (24, 74, 636, 596)
    right_box = (656, 74, 1256, 596)
    draw.rounded_rectangle(left_box, radius=12, fill=CARD, outline=BORDER, width=1)
    draw.rounded_rectangle(right_box, radius=12, fill=CARD, outline=BORDER, width=1)

    # =========================================================================
    # LEFT PANEL: Enemy HP Sensitivity Sweep with Wilson 95% CI Error Bars
    # =========================================================================
    lx0, ly0, lx1, ly1 = left_box
    draw.text((lx0 + 18, ly0 + 14), "1D Sensitivity Sweep: Enemy HP vs Win-Rate", fill=TXT, font=f_panel)
    draw.text(
        (lx0 + 18, ly0 + 36),
        "1,000 trials per HP step | Error bars = Wilson 95% CI | Band = 45%-55% balance target",
        fill=MUTED,
        font=f_small,
    )

    px0 = lx0 + 62
    px1 = lx1 - 26
    py0 = ly0 + 74
    py1 = ly1 - 74
    pw = px1 - px0
    ph = py1 - py0

    sweep = data["sweep"]
    hp_vals = [float(p["enemy_hp"]) for p in sweep]
    hp_min, hp_max = min(hp_vals), max(hp_vals)
    hp_pad = (hp_max - hp_min) * 0.06
    x_lo, x_hi = hp_min - hp_pad, hp_max + hp_pad

    def x_for_hp(hp):
        return int(round(px0 + ((hp - x_lo) / (x_hi - x_lo)) * pw))

    def y_for_wr(wr):
        return int(round(py1 - wr * ph))

    # Target balance band (45% - 55%)
    band_lo, band_hi = data["target_band"]
    by_top = y_for_wr(band_hi)
    by_bot = y_for_wr(band_lo)
    odraw.rectangle((px0, by_top, px1, by_bot), fill=EMERALD_BAND)
    draw.line([(px0, by_top), (px1, by_top)], fill=EMERALD, width=1)
    draw.line([(px0, by_bot), (px1, by_bot)], fill=EMERALD, width=1)
    draw_dashed_hline(draw, px0, px1, y_for_wr(0.50), EMERALD_LT, dash=6, gap=5, width=1)

    # Horizontal gridlines
    for pct in [0, 20, 40, 60, 80, 100]:
        gy = y_for_wr(pct / 100.0)
        draw.line([(px0, gy), (px1, gy)], fill=GRID, width=1)
        lbl = f"{pct}%"
        tw, th = text_size(draw, lbl, f_small)
        draw.text((px0 - tw - 10, gy - th // 2), lbl, fill=MUTED, font=f_small)

    # Vertical gridlines & X-axis labels
    for pt in sweep:
        hp = int(pt["enemy_hp"])
        gx = x_for_hp(hp)
        draw.line([(gx, py0), (gx, py1)], fill=(38, 50, 68, 255), width=1)
        lbl = f"{hp}"
        tw, _ = text_size(draw, lbl, f_small)
        draw.text((gx - tw // 2, py1 + 10), lbl, fill=MUTED, font=f_small)

    # Axes border
    draw.line([(px0, py0), (px0, py1)], fill=BORDER, width=2)
    draw.line([(px0, py1), (px1, py1)], fill=BORDER, width=2)

    # Band label positioned cleanly on the right side inside band
    band_lbl = "Target Band (45%-55%)"
    bw_t, bh_t = text_size(draw, band_lbl, f_small_b)
    draw.text((px1 - bw_t - 8, by_top - bh_t - 6), band_lbl, fill=EMERALD_LT, font=f_small_b)

    # Connect points with smooth polyline
    pts_xy = [(x_for_hp(p["enemy_hp"]), y_for_wr(p["win_rate"])) for p in sweep]
    for i in range(len(pts_xy) - 1):
        draw.line([pts_xy[i], pts_xy[i + 1]], fill=CYAN, width=3)

    # Draw Wilson 95% CI error bars and markers
    for idx, pt in enumerate(sweep):
        cx = x_for_hp(pt["enemy_hp"])
        cy = y_for_wr(pt["win_rate"])
        y_hi = y_for_wr(pt["ci_high"])
        y_lo = y_for_wr(pt["ci_low"])
        in_band = band_lo <= pt["win_rate"] <= band_hi
        col = EMERALD_LT if in_band else CYAN

        # Error bar stem & caps
        draw.line([(cx, y_hi), (cx, y_lo)], fill=TXT, width=2)
        draw.line([(cx - 5, y_hi), (cx + 5, y_hi)], fill=TXT, width=2)
        draw.line([(cx - 5, y_lo), (cx + 5, y_lo)], fill=TXT, width=2)

        # Marker dot
        r = 6 if in_band else 5
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=col, outline=(15, 23, 42, 255), width=2)
        if in_band:
            draw.ellipse((cx - 10, cy - 10, cx + 10, cy + 10), outline=EMERALD_LT, width=2)

        # Label every point cleanly (alternate above/below or offset right to avoid overlap)
        pct_lbl = f"{pt['win_rate'] * 100.0:.1f}%"
        lw, lh = text_size(draw, pct_lbl, f_small_b if in_band else f_small)
        if idx == 0:
            draw.text((cx + 8, cy - lh // 2 - 12), pct_lbl, fill=TXT, font=f_small)
        elif idx == len(sweep) - 1:
            draw.text((cx - lw - 8, cy + 6), pct_lbl, fill=TXT, font=f_small)
        elif in_band:
            draw.text((cx + 12, by_top - lh - 6), f"{pct_lbl} (base)", fill=EMERALD_LT, font=f_small_b)
        elif idx % 2 == 1:
            draw.text((cx + 8, y_hi - lh - 2), pct_lbl, fill=TXT, font=f_small)
        else:
            draw.text((cx - lw - 8, y_lo + 3), pct_lbl, fill=TXT, font=f_small)

    # X-axis title and legend
    x_title = "Enemy Max HP"
    xtw, _ = text_size(draw, x_title, f_label_b)
    draw.text((px0 + (pw - xtw) // 2, py1 + 32), x_title, fill=TXT, font=f_label_b)

    leg_y = ly1 - 24
    draw.ellipse((lx0 + 18, leg_y + 2, lx0 + 28, leg_y + 12), fill=CYAN)
    draw.text((lx0 + 34, leg_y), "Sweep point + 95% Wilson CI", fill=MUTED, font=f_small)
    draw.ellipse((lx0 + 224, leg_y + 2, lx0 + 234, leg_y + 12), fill=EMERALD_LT)
    draw.text((lx0 + 240, leg_y), "Inside target balance band", fill=MUTED, font=f_small)

    # =========================================================================
    # RIGHT PANEL: Baseline vs Regressed Run Duration Histogram + Percentile Table
    # =========================================================================
    rx0, ry0, rx1, ry1 = right_box
    draw.text((rx0 + 18, ry0 + 14), "Run Duration (TTK): Baseline vs Regressed", fill=TXT, font=f_panel)
    draw.text(
        (rx0 + 18, ry0 + 36),
        "2,000 trials each | +35% enemy damage shifts survival time & collapses win-rate",
        fill=MUTED,
        font=f_small,
    )

    base_run = data["baseline"]
    reg_run = data["regressed"]
    rep = data["regression_report"]

    # Legend + Regression FAIL badge
    rl_y = ry0 + 62
    draw.rounded_rectangle((rx0 + 18, rl_y + 2, rx0 + 32, rl_y + 14), radius=3, fill=CYAN)
    draw.text((rx0 + 38, rl_y + 1), "Baseline v1.0", fill=TXT, font=f_small)
    draw.rounded_rectangle((rx0 + 132, rl_y + 2, rx0 + 146, rl_y + 14), radius=3, fill=ROSE)
    draw.text((rx0 + 152, rl_y + 1), "Regressed (+35% Dmg)", fill=TXT, font=f_small)

    delta_pp = rep["win_rate_delta"] * 100.0
    badge_txt = f"GATE FAIL: {delta_pp:+.1f} pp ({rep['alerts_count']} alerts)"
    btw, bth = text_size(draw, badge_txt, f_small_b)
    bx_right = rx1 - 18
    bx_left = bx_right - btw - 18
    draw.rounded_rectangle(
        (bx_left, rl_y - 3, bx_right, rl_y + bth + 7),
        radius=6,
        fill=(127, 29, 29, 255),
        outline=ROSE_LT,
        width=1,
    )
    draw.text((bx_left + 9, rl_y + 1), badge_txt, fill=ROSE_LT, font=f_small_b)

    # Histogram area
    hx0 = rx0 + 58
    hx1 = rx1 - 24
    hy0 = ry0 + 114
    hy1 = ry1 - 186
    hw = hx1 - hx0
    hh = hy1 - hy0

    base_d = np.array(base_run["durations"], dtype=np.float64)
    reg_d = np.array(reg_run["durations"], dtype=np.float64)
    d_min = max(0.0, float(np.floor(min(base_d.min(), reg_d.min()) - 1.0)))
    d_max = float(np.ceil(max(base_d.max(), reg_d.max()) + 1.0))
    n_bins = 28
    edges = np.linspace(d_min, d_max, n_bins + 1)
    h_base, _ = np.histogram(base_d, bins=edges)
    h_reg, _ = np.histogram(reg_d, bins=edges)
    pct_base = (h_base / float(len(base_d))) * 100.0
    pct_reg = (h_reg / float(len(reg_d))) * 100.0
    y_max = max(float(pct_base.max()), float(pct_reg.max())) * 1.18
    y_max = max(10.0, np.ceil(y_max / 5.0) * 5.0)

    def x_for_sec(sec):
        return int(round(hx0 + ((sec - d_min) / (d_max - d_min)) * hw))

    def y_for_pct(p):
        return int(round(hy1 - (p / y_max) * hh))

    # Horizontal gridlines
    step_y = 5.0 if y_max <= 25.0 else 10.0
    y_tick = 0.0
    while y_tick <= y_max + 1e-6:
        gy = y_for_pct(y_tick)
        draw.line([(hx0, gy), (hx1, gy)], fill=GRID, width=1)
        lbl = f"{int(round(y_tick))}%"
        tw, th = text_size(draw, lbl, f_small)
        draw.text((hx0 - tw - 8, gy - th // 2), lbl, fill=MUTED, font=f_small)
        y_tick += step_y

    # Draw semi-transparent histogram bars on overlay
    for i in range(n_bins):
        bx0 = x_for_sec(edges[i]) + 1
        bx1 = x_for_sec(edges[i + 1]) - 1
        if bx1 <= bx0:
            bx1 = bx0 + 1
        if pct_base[i] > 0:
            by = y_for_pct(pct_base[i])
            odraw.rectangle((bx0, by, bx1, hy1), fill=CYAN_FILL, outline=(56, 189, 248, 200), width=1)
        if pct_reg[i] > 0:
            ry_bar = y_for_pct(pct_reg[i])
            odraw.rectangle((bx0, ry_bar, bx1, hy1), fill=ROSE_FILL, outline=(244, 63, 94, 210), width=1)

    # Composite alpha overlays onto base before drawing crisp foreground lines/labels
    img = Image.alpha_composite(base, overlay)
    draw = ImageDraw.Draw(img)

    # Axes
    draw.line([(hx0, hy0), (hx0, hy1)], fill=BORDER, width=2)
    draw.line([(hx0, hy1), (hx1, hy1)], fill=BORDER, width=2)

    # X-axis ticks (every 4 or 5 seconds)
    t_step = 4 if (d_max - d_min) <= 32 else 5
    t_start = int(np.ceil(d_min / t_step) * t_step)
    for sec in range(t_start, int(d_max) + 1, t_step):
        gx = x_for_sec(sec)
        draw.line([(gx, hy1), (gx, hy1 + 5)], fill=MUTED, width=1)
        lbl = f"{sec}s"
        tw, _ = text_size(draw, lbl, f_small)
        draw.text((gx - tw // 2, hy1 + 8), lbl, fill=MUTED, font=f_small)

    x_hist_lbl = "Fight Duration / Time-to-Outcome (seconds)"
    xhl_w, _ = text_size(draw, x_hist_lbl, f_small_b)
    draw.text((hx0 + (hw - xhl_w) // 2, hy1 + 26), x_hist_lbl, fill=TXT, font=f_small_b)

    # Vertical p50 & p90 markers
    bx_p50 = x_for_sec(base_run["p50"])
    rx_p50 = x_for_sec(reg_run["p50"])
    bx_p90 = x_for_sec(base_run["p90"])
    rx_p90 = x_for_sec(reg_run["p90"])

    draw_dashed_vline(draw, bx_p50, hy0 + 4, hy1, CYAN, dash=5, gap=3, width=2)
    draw_dashed_vline(draw, rx_p50, hy0 + 4, hy1, ROSE_LT, dash=5, gap=3, width=2)
    draw_dashed_vline(draw, bx_p90, hy0 + 24, hy1, (125, 211, 252, 255), dash=2, gap=4, width=1)
    draw_dashed_vline(draw, rx_p90, hy0 + 24, hy1, (253, 164, 175, 255), dash=2, gap=4, width=1)

    # p50 callout tags positioned cleanly above plot top
    b_tag = f"Base p50={base_run['p50']:.1f}s"
    r_tag = f"Reg p50={reg_run['p50']:.1f}s"
    btw2, bth2 = text_size(draw, b_tag, f_small_b)
    rtw2, rth2 = text_size(draw, r_tag, f_small_b)

    # Ensure tags never collide horizontally
    r_tx = max(hx0 + 2, min(rx_p50 - rtw2 // 2, hx1 - rtw2 - 2))
    b_tx = max(hx0 + 2, min(bx_p50 - btw2 // 2, hx1 - btw2 - 2))
    if abs((b_tx + btw2 // 2) - (r_tx + rtw2 // 2)) < (btw2 + rtw2) // 2 + 12:
        r_tx = max(hx0 + 2, rx_p50 - rtw2 - 6)
        b_tx = min(hx1 - btw2 - 2, bx_p50 + 6)

    tag_y = hy0 - 18
    draw.text((r_tx, tag_y), r_tag, fill=ROSE_LT, font=f_small_b)
    draw.text((b_tx, tag_y), b_tag, fill=CYAN, font=f_small_b)

    # Clean Summary Metrics Table at bottom of right panel (p10 / p50 / p90 / p99 + Wilson CI)
    tb_x0, tb_y0, tb_x1, tb_y1 = rx0 + 18, ry1 - 134, rx1 - 18, ry1 - 18
    draw.rounded_rectangle((tb_x0, tb_y0, tb_x1, tb_y1), radius=8, fill=SUBCARD, outline=BORDER, width=1)

    cols = [
        ("Build", tb_x0 + 12),
        ("Win-Rate (95% Wilson CI)", tb_x0 + 132),
        ("p10", tb_x0 + 340),
        ("p50", tb_x0 + 398),
        ("p90", tb_x0 + 456),
        ("p99", tb_x0 + 514),
    ]
    hy_hdr = tb_y0 + 12
    for name, cx in cols:
        draw.text((cx, hy_hdr), name, fill=MUTED, font=f_small_b)
    draw.line([(tb_x0 + 10, tb_y0 + 32), (tb_x1 - 10, tb_y0 + 32)], fill=BORDER, width=1)

    def draw_row(y, name, color, run):
        wr_str = f"{run['win_rate'] * 100.0:.1f}% [{run['ci_low'] * 100.0:.1f}%, {run['ci_high'] * 100.0:.1f}%]"
        vals = [
            (name, color, f_small_b),
            (wr_str, TXT, f_small),
            (f"{run['p10']:.1f}s", TXT, f_small),
            (f"{run['p50']:.1f}s", color, f_small_b),
            (f"{run['p90']:.1f}s", TXT, f_small),
            (f"{run['p99']:.1f}s", TXT, f_small),
        ]
        for (val, col_c, fnt), (_, cx) in zip(vals, cols):
            draw.text((cx, y), val, fill=col_c, font=fnt)

    draw_row(tb_y0 + 42, "Baseline v1.0", CYAN, base_run)
    draw_row(tb_y0 + 68, "Regressed (+35%)", ROSE_LT, reg_run)

    foot = (
        f"Gate verdict: FAIL  |  Wilson CIs disjoint: {'YES' if not rep['ci_overlaps'] else 'NO'}  |  "
        f"p50 shift: {rep['p50_rel_delta'] * 100.0:+.1f}%  |  p90 shift: {rep['p90_rel_delta'] * 100.0:+.1f}%"
    )
    draw.text((tb_x0 + 12, tb_y0 + 94), foot, fill=AMBER, font=f_small_b)

    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    img.convert("RGB").save(out_path, format="PNG", optimize=True)


def main():
    script_dir = os.path.dirname(os.path.abspath(__file__))
    dump_arg = sys.argv[1] if len(sys.argv) >= 2 else None
    out_path = (
        sys.argv[2]
        if len(sys.argv) >= 3
        else os.path.join(script_dir, "media", "monte-carlo.png")
    )
    data = obtain_data(script_dir, dump_arg)
    render_chart(data, out_path)
    sz_kb = os.path.getsize(out_path) / 1024.0
    print(f"wrote {out_path} ({sz_kb:.1f} KB)")


if __name__ == "__main__":
    main()
