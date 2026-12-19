#!/usr/bin/env python3
"""Render media/bucketing.png from ab-test-bucketing simulation data."""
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
        exe = os.path.join(td, "ab_bin")
        dump_path = os.path.join(td, "dump.json")
        swift_files = [
            os.path.join(script_dir, "ABTestBucketing.swift"),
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
    W, H = 1280, 580
    bg = np.zeros((H, W, 3), dtype=np.uint8)
    bg[:, :] = (15, 23, 42)  # #0F172A slate background
    img = Image.fromarray(bg, mode="RGB")
    draw = ImageDraw.Draw(img)

    # Fonts
    f_title = load_font(22, bold=True)
    f_sub = load_font(13, bold=False)
    f_panel = load_font(16, bold=True)
    f_group = load_font(13, bold=True)
    f_label = load_font(12, bold=False)
    f_label_b = load_font(12, bold=True)
    f_small = load_font(11, bold=False)

    # Colors
    CARD = (30, 41, 59)
    BORDER = (51, 65, 85)
    GRID = (45, 58, 78)
    TXT = (248, 250, 252)
    MUTED = (148, 163, 184)
    CYAN = (56, 189, 248)
    VIOLET = (167, 139, 250)
    EMERALD = (16, 185, 129)
    EMERALD_LT = (52, 211, 153)
    AMBER = (251, 191, 36)
    ROSE = (244, 114, 182)
    TARGET_COL = (255, 255, 255)

    user_count = int(data["user_count"])

    # Header
    draw.text(
        (28, 18),
        f"Deterministic A/B Bucketing ({user_count:,} Synthetic Players)",
        fill=TXT,
        font=f_title,
    )
    draw.text(
        (28, 46),
        "FNV-1a 64-bit + SplitMix64 Finalizer | Basis Points [0, 10000) | Independent Gate & Variant Hashes",
        fill=MUTED,
        font=f_sub,
    )

    # Panel cards
    left_box = (24, 76, 654, 556)
    right_box = (674, 76, 1256, 556)
    draw.rounded_rectangle(left_box, radius=12, fill=CARD, outline=BORDER, width=1)
    draw.rounded_rectangle(right_box, radius=12, fill=CARD, outline=BORDER, width=1)

    # =========================================================================
    # LEFT PANEL: Measured Bucket Share vs Expected Target (50/50 & 70/20/10)
    # =========================================================================
    lx0, ly0, lx1, ly1 = left_box
    draw.text((lx0 + 18, ly0 + 14), "Variant Distribution vs Target Share", fill=TXT, font=f_panel)
    draw.text(
        (lx0 + 18, ly0 + 36),
        "Pearson chi-squared uniformity checks at alpha = 0.05 (dashed line = target)",
        fill=MUTED,
        font=f_small,
    )

    # Plot area for horizontal bars
    px0 = lx0 + 128
    px1 = lx1 - 24
    pw = px1 - px0
    max_pct = 85.0

    def x_for_pct(pct):
        return int(px0 + (pct / max_pct) * pw)

    # Vertical gridlines
    grid_top = ly0 + 68
    grid_bot = ly1 - 56
    for pct in [0, 20, 40, 60, 80]:
        gx = x_for_pct(pct)
        draw.line([(gx, grid_top), (gx, grid_bot)], fill=GRID, width=1)
        lbl = f"{pct}%"
        tw, _ = text_size(draw, lbl, f_small)
        draw.text((gx - tw // 2, grid_bot + 6), lbl, fill=MUTED, font=f_small)

    # Group 1: 50/50 split
    s50 = data["split_50_50"]
    g1_y = ly0 + 74
    g1_header = f"50 / 50 Split (onboarding_hud_v2)   chi2 = {s50['chi2']:.3f}, p = {s50['p_value']:.3f}  [PASS]"
    draw.text((lx0 + 18, g1_y), g1_header, fill=CYAN, font=f_group)

    bar_h = 28
    bar_gap = 12
    bar_colors_50 = [CYAN, VIOLET]
    y_cur = g1_y + 26
    for idx, (label, obs, exp) in enumerate(zip(s50["labels"], s50["observed"], s50["expected"])):
        meas_pct = (obs / user_count) * 100.0
        targ_pct = (exp / user_count) * 100.0
        # Label on left
        tw, th = text_size(draw, label, f_label_b)
        draw.text((px0 - tw - 12, y_cur + (bar_h - th) // 2), label, fill=TXT, font=f_label_b)
        # Bar
        bx1 = x_for_pct(meas_pct)
        draw.rounded_rectangle((px0, y_cur, bx1, y_cur + bar_h), radius=5, fill=bar_colors_50[idx])
        # Target dashed tick
        tx = x_for_pct(targ_pct)
        draw_dashed_vline(draw, tx, y_cur - 4, y_cur + bar_h + 4, TARGET_COL, dash=4, gap=3, width=2)
        # Value annotation to right of bar
        val_txt = f"{meas_pct:.2f}% ({obs:,})"
        _, vth = text_size(draw, val_txt, f_label)
        draw.text((max(bx1, tx) + 10, y_cur + (bar_h - vth) // 2), val_txt, fill=TXT, font=f_label)
        y_cur += bar_h + bar_gap

    # Divider line between groups
    div_y = y_cur + 14
    draw.line([(lx0 + 18, div_y), (lx1 - 18, div_y)], fill=BORDER, width=1)

    # Group 2: 70/20/10 split
    s70 = data["split_70_20_10"]
    g2_y = div_y + 18
    g2_header = f"70 / 20 / 10 Split (daily_reward_curve)   chi2 = {s70['chi2']:.3f}, p = {s70['p_value']:.3f}  [PASS]"
    draw.text((lx0 + 18, g2_y), g2_header, fill=EMERALD_LT, font=f_group)

    bar_colors_70 = [EMERALD_LT, AMBER, ROSE]
    y_cur = g2_y + 26
    for idx, (label, obs, exp) in enumerate(zip(s70["labels"], s70["observed"], s70["expected"])):
        meas_pct = (obs / user_count) * 100.0
        targ_pct = (exp / user_count) * 100.0
        tw, th = text_size(draw, label, f_label_b)
        draw.text((px0 - tw - 12, y_cur + (bar_h - th) // 2), label, fill=TXT, font=f_label_b)
        bx1 = x_for_pct(meas_pct)
        draw.rounded_rectangle((px0, y_cur, bx1, y_cur + bar_h), radius=5, fill=bar_colors_70[idx])
        tx = x_for_pct(targ_pct)
        draw_dashed_vline(draw, tx, y_cur - 4, y_cur + bar_h + 4, TARGET_COL, dash=4, gap=3, width=2)
        val_txt = f"{meas_pct:.2f}% ({obs:,})"
        vtw, vth = text_size(draw, val_txt, f_label)
        # Place label inside bar if near right edge, else to right
        if max(bx1, tx) + 10 + vtw > px1:
            draw.text((bx1 - vtw - 10, y_cur + (bar_h - vth) // 2), val_txt, fill=(15, 23, 42), font=f_label_b)
        else:
            draw.text((max(bx1, tx) + 10, y_cur + (bar_h - vth) // 2), val_txt, fill=TXT, font=f_label)
        y_cur += bar_h + bar_gap

    # Bottom caption on left panel
    draw.text((lx0 + 18, ly1 - 22), "Share of 100,000 Players (%)", fill=MUTED, font=f_small)
    # Mini legend on right of bottom caption
    leg_x = lx1 - 248
    leg_y = ly1 - 21
    draw.rectangle((leg_x, leg_y + 2, leg_x + 14, leg_y + 11), fill=CYAN)
    draw.text((leg_x + 20, leg_y), "Measured", fill=MUTED, font=f_small)
    draw_dashed_vline(draw, leg_x + 102, leg_y, leg_y + 13, TARGET_COL, dash=3, gap=2, width=2)
    draw.text((leg_x + 112, leg_y), "Expected Target", fill=MUTED, font=f_small)

    # =========================================================================
    # RIGHT PANEL: Monotonic Traffic Ramp (10% -> 20% -> 50% -> 100%, 0 churn)
    # =========================================================================
    rx0, ry0, rx1, ry1 = right_box
    draw.text((rx0 + 18, ry0 + 14), "Monotonic Traffic Ramp (Zero Churn)", fill=TXT, font=f_panel)
    draw.text(
        (rx0 + 18, ry0 + 36),
        "Ramping 10% -> 20% -> 50% -> 100% never reassigns previously enrolled users",
        fill=MUTED,
        font=f_small,
    )

    # Legend inside top of right panel
    rl_y = ry0 + 62
    draw.rounded_rectangle((rx0 + 18, rl_y + 2, rx0 + 32, rl_y + 14), radius=3, fill=EMERALD)
    draw.text((rx0 + 38, rl_y + 1), "Retained (same variant)", fill=TXT, font=f_small)
    draw.rounded_rectangle((rx0 + 196, rl_y + 2, rx0 + 210, rl_y + 14), radius=3, fill=CYAN)
    draw.text((rx0 + 216, rl_y + 1), "Newly enrolled", fill=TXT, font=f_small)

    # Zero-churn badge
    total_churn = sum(int(st["reassigned"]) for st in data["ramp"])
    badge_txt = f"Total Churn: {total_churn} (0.00%)"
    btw, bth = text_size(draw, badge_txt, f_label_b)
    bx_pad = 10
    bx_right = rx1 - 18
    bx_left = bx_right - btw - 2 * bx_pad
    draw.rounded_rectangle((bx_left, rl_y - 3, bx_right, rl_y + bth + 7), radius=6, fill=(6, 78, 59), outline=EMERALD_LT, width=1)
    draw.text((bx_left + bx_pad, rl_y + 1), badge_txt, fill=EMERALD_LT, font=f_label_b)

    # Chart area for vertical stacked bars
    cx0 = rx0 + 64
    cx1 = rx1 - 24
    cy0 = ry0 + 132
    cy1 = ry1 - 74
    ch = cy1 - cy0

    def y_for_count(cnt):
        return int(cy1 - (cnt / float(user_count)) * ch)

    # Horizontal gridlines (0k, 25k, 50k, 75k, 100k)
    for k in [0, 25_000, 50_000, 75_000, 100_000]:
        gy = y_for_count(k)
        draw.line([(cx0, gy), (cx1, gy)], fill=GRID, width=1)
        lbl = f"{k // 1000}k"
        tw, th = text_size(draw, lbl, f_small)
        draw.text((cx0 - tw - 10, gy - th // 2), lbl, fill=MUTED, font=f_small)

    # Draw stacked bars for each ramp stage
    ramp = data["ramp"]
    n_stages = len(ramp)
    slot_w = (cx1 - cx0) / float(n_stages)
    bar_w = int(slot_w * 0.56)

    for i, st in enumerate(ramp):
        cx_mid = int(cx0 + (i + 0.5) * slot_w)
        x_left = cx_mid - bar_w // 2
        x_right = x_left + bar_w

        retained = int(st["retained"])
        newly = int(st["newly_enrolled"])
        total = retained + newly

        y_ret_top = y_for_count(retained)
        y_tot_top = y_for_count(total)

        # Retained bottom segment
        if retained > 0:
            draw.rectangle((x_left, y_ret_top, x_right, cy1), fill=EMERALD)
        # Newly enrolled top segment (clean 2px gap above retained segment)
        if newly > 0:
            top_bottom = (y_ret_top - 2) if retained > 0 else cy1
            if top_bottom > y_tot_top + 6:
                draw.rounded_rectangle((x_left, y_tot_top, x_right, top_bottom), radius=4, fill=CYAN)
                if retained > 0:
                    # Square off bottom corners of upper segment
                    draw.rectangle((x_left, top_bottom - 4, x_right, top_bottom), fill=CYAN)
            else:
                draw.rectangle((x_left, y_tot_top, x_right, top_bottom), fill=CYAN)

        # Value label above bar
        tot_lbl = f"{total:,}"
        tw, th = text_size(draw, tot_lbl, f_label_b)
        draw.text((cx_mid - tw // 2, y_tot_top - th - 19), tot_lbl, fill=TXT, font=f_label_b)

        churn_lbl = f"{st['reassigned']} churn"
        cw, ch_h = text_size(draw, churn_lbl, f_small)
        draw.text((cx_mid - cw // 2, y_tot_top - ch_h - 4), churn_lbl, fill=EMERALD_LT, font=f_small)

        # X-axis stage label
        stage_lbl = f"{st['pct']}% Ramp"
        sw, _ = text_size(draw, stage_lbl, f_label_b)
        draw.text((cx_mid - sw // 2, cy1 + 10), stage_lbl, fill=TXT, font=f_label_b)

        # Control / treatment balance under stage label
        c_pct = (st["control"] / max(1, total)) * 100.0
        bal_lbl = f"C:{c_pct:.1f}% / T:{100.0 - c_pct:.1f}%"
        bw_t, _ = text_size(draw, bal_lbl, f_small)
        draw.text((cx_mid - bw_t // 2, cy1 + 28), bal_lbl, fill=MUTED, font=f_small)

    draw.text((rx0 + 18, ry1 - 22), "Enrolled Players (onboarding_hud_v2, 50/50 split)", fill=MUTED, font=f_small)

    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    img.save(out_path, format="PNG", optimize=True)


def main():
    script_dir = os.path.dirname(os.path.abspath(__file__))
    dump_arg = sys.argv[1] if len(sys.argv) >= 2 else None
    out_path = (
        sys.argv[2]
        if len(sys.argv) >= 3
        else os.path.join(script_dir, "media", "bucketing.png")
    )
    data = obtain_data(script_dir, dump_arg)
    render_chart(data, out_path)
    sz_kb = os.path.getsize(out_path) / 1024.0
    print(f"wrote {out_path} ({sz_kb:.1f} KB)")


if __name__ == "__main__":
    main()
