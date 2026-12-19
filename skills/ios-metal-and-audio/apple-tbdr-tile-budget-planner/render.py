#!/usr/bin/env python3
import sys
sys.dont_write_bytecode = True

import json
import os
import subprocess
import tempfile
import numpy as np
from PIL import Image, ImageDraw, ImageFont


def load_font(size: int, bold: bool = False):
    candidates = [
        "/System/Library/Fonts/Helvetica.ttc",
        "/System/Library/Fonts/HelveticaNeue.ttc",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    ]
    for path in candidates:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size=size, index=1 if (bold and path.endswith(".ttc")) else 0)
            except Exception:
                try:
                    return ImageFont.truetype(path, size=size)
                except Exception:
                    pass
    return ImageFont.load_default()


def fetch_swift_dump(skill_dir: str) -> dict:
    with tempfile.TemporaryDirectory() as td:
        exe = os.path.join(td, "tbdr_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(skill_dir, "TBDRBudgetPlanner.swift"),
            os.path.join(skill_dir, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def draw_dashed_hline(draw, x0, x1, y, color, dash=8, gap=6, width=2):
    x = x0
    while x < x1:
        draw.line([(x, y), (min(x + dash, x1), y)], fill=color, width=width)
        x += dash + gap


def text_width(draw, text, font):
    bbox = draw.textbbox((0, 0), text, font=font)
    return bbox[2] - bbox[0]


def main():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = fetch_swift_dump(skill_dir)

    W, H = 1160, 560
    bg = (14, 18, 27)
    card = (22, 28, 41)
    border = (52, 65, 88)
    grid_c = (38, 48, 66)
    text_hi = (236, 241, 250)
    text_mid = (165, 179, 204)
    text_dim = (122, 138, 166)

    c_cyan = (64, 196, 232)
    c_green = (72, 204, 138)
    c_amber = (242, 178, 64)
    c_coral = (238, 96, 92)
    c_purple = (166, 126, 244)

    img = Image.new("RGB", (W, H), bg)
    draw = ImageDraw.Draw(img)

    f_title = load_font(22, bold=True)
    f_sub = load_font(14, bold=False)
    f_head = load_font(16, bold=True)
    f_label = load_font(12, bold=True)
    f_body = load_font(12, bold=False)
    f_small = load_font(11, bold=False)

    draw.text((24, 16), "Apple Silicon TBDR Tile Memory Budget & DRAM Bandwidth Planner", fill=text_hi, font=f_title)
    draw.text((24, 46), f"Measured from TBDRBudgetPlanner.swift --dump ({data['resolution']} render target, 1 GB = 10^9 B)", fill=text_mid, font=f_sub)

    # Panel boxes
    left_card = (24, 78, 568, 536)
    right_card = (588, 78, 1136, 536)
    draw.rounded_rectangle(left_card, radius=10, fill=card, outline=border, width=2)
    draw.rounded_rectangle(right_card, radius=10, fill=card, outline=border, width=2)

    # ---------------- LEFT PANEL: Tile Memory Footprint ----------------
    draw.text((40, 92), "1. On-Chip Tile Memory (B/px = KB per 32x32 Tile)", fill=text_hi, font=f_head)
    draw.text((40, 114), "Crossing 32 KB forces 32x32 -> 16x16 tile step-down on 32 KB GPUs", fill=text_dim, font=f_small)

    lx0, ly0, lx1, ly1 = 92, 152, 546, 444
    max_y = 70.0  # bytes/px (= KB at 32x32)

    def ly(val):
        return ly1 - (val / max_y) * (ly1 - ly0)

    # Horizontal grid
    for tick in [0, 16, 32, 48, 64]:
        y = ly(tick)
        draw.line([(lx0, y), (lx1, y)], fill=grid_c, width=1)
        lbl = f"{tick}"
        tw = text_width(draw, lbl, f_small)
        draw.text((lx0 - tw - 8, y - 6), lbl, fill=text_mid, font=f_small)
    draw.line([(lx0, ly0), (lx0, ly1)], fill=text_dim, width=2)
    draw.line([(lx0, ly1), (lx1, ly1)], fill=text_dim, width=2)
    draw.text((34, 134), "B/px (KB@32x32)", fill=text_mid, font=f_small)

    # Budget thresholds
    y32 = ly(32.0)
    y64 = ly(64.0)
    draw_dashed_hline(draw, lx0, lx1, y32, c_amber, dash=8, gap=5, width=2)
    draw.text((lx0 + 6, y32 - 17), "32 KB classic tile limit (32 B/px @ 32x32)", fill=c_amber, font=f_small)
    draw_dashed_hline(draw, lx0, lx1, y64, c_purple, dash=8, gap=5, width=2)
    draw.text((lx0 + 6, y64 - 17), "64 KB newer tile limit (64 B/px @ 32x32)", fill=c_purple, font=f_small)

    scenarios = data["tile_scenarios"]
    bar_colors = [c_green, c_cyan, c_amber, c_coral]
    n = len(scenarios)
    slot_w = (lx1 - lx0) / n
    bar_w = int(slot_w * 0.62)

    for i, sc in enumerate(scenarios):
        cx = lx0 + slot_w * (i + 0.5)
        val = sc["bytes_per_px"]
        top_y = ly(val)
        bx0 = int(cx - bar_w / 2)
        bx1 = int(cx + bar_w / 2)
        col = bar_colors[i % len(bar_colors)]
        draw.rounded_rectangle((bx0, top_y, bx1, ly1), radius=5, fill=col)

        # Value label above bar
        val_txt = f"{val} B/px"
        tw = text_width(draw, val_txt, f_label)
        draw.text((cx - tw / 2, top_y - 18), val_txt, fill=text_hi, font=f_label)

        # Compact tile size label cleanly inside bar (or above if bar is short)
        tile_txt = sc["selected_32kb_tier"] + " tile"
        tw2 = text_width(draw, tile_txt, f_small)
        bar_h = ly1 - top_y
        if bar_h >= 46:
            draw.text((cx - tw2 / 2, top_y + 12), tile_txt, fill=(14, 20, 30), font=f_small)
        else:
            draw.text((cx - tw2 / 2, top_y - 32), tile_txt, fill=text_mid, font=f_small)

        # Two-line X label
        lines = sc["label"].split("\n")
        for li, line in enumerate(lines):
            lw = text_width(draw, line, f_small)
            draw.text((cx - lw / 2, ly1 + 10 + li * 15), line, fill=text_hi if li == 0 else text_dim, font=f_small)

    # Legend note at bottom of left panel
    draw.text((40, 496), "Note: 32 KB / 64 KB are architectural reference budgets (exact limits vary by GPU SKU).", fill=text_dim, font=f_small)
    draw.text((40, 512), "16x16 tiles hold 4x more B/px (up to 128 B/px in 32 KB) at higher tile dispatch overhead.", fill=text_dim, font=f_small)

    # ---------------- RIGHT PANEL: DRAM Bandwidth GB/s ----------------
    draw.text((604, 92), "2. Frame DRAM Bandwidth: Naive Load/Store vs TBDR (GB/s)", fill=text_hi, font=f_head)
    draw.text((604, 114), "Memoryless depth + MSAA resolve eliminates off-chip read/write round-trips", fill=text_dim, font=f_small)

    rx0, ry0, rx1, ry1 = 650, 174, 1114, 444
    bw_items = data["bandwidth_scenarios"]
    max_bw = max(item["naive_gbps_120"] for item in bw_items) * 1.15
    max_bw = max(28.0, float(int(np.ceil(max_bw / 5.0) * 5)))

    def ry(val):
        return ry1 - (val / max_bw) * (ry1 - ry0)

    # Grid lines
    step = 5
    for tick in range(0, int(max_bw) + 1, step):
        y = ry(tick)
        draw.line([(rx0, y), (rx1, y)], fill=grid_c, width=1)
        lbl = f"{tick}"
        tw = text_width(draw, lbl, f_small)
        draw.text((rx0 - tw - 8, y - 6), lbl, fill=text_mid, font=f_small)
    draw.line([(rx0, ry0), (rx0, ry1)], fill=text_dim, width=2)
    draw.line([(rx0, ry1), (rx1, ry1)], fill=text_dim, width=2)
    draw.text((604, 156), "GB/s", fill=text_mid, font=f_small)

    # Legend bar above plot
    legend_entries = [
        ("Naive 60Hz", (214, 128, 72)),
        ("Naive 120Hz", c_coral),
        ("TBDR 60Hz", c_cyan),
        ("TBDR 120Hz", c_green),
    ]
    lx_cur = 606
    for lab, col in legend_entries:
        draw.rounded_rectangle((lx_cur, 138, lx_cur + 12, 150), radius=2, fill=col)
        draw.text((lx_cur + 17, 137), lab, fill=text_mid, font=f_small)
        lx_cur += text_width(draw, lab, f_small) + 34

    # Grouped bars (4 bars per scenario)
    m = len(bw_items)
    grp_w = (rx1 - rx0) / m
    sub_w = 24
    gap = 5
    total_bars_w = 4 * sub_w + 3 * gap

    for i, item in enumerate(bw_items):
        gx = rx0 + grp_w * (i + 0.5)
        start_x = gx - total_bars_w / 2
        vals = [
            (item["naive_gbps_60"], (214, 128, 72)),
            (item["naive_gbps_120"], c_coral),
            (item["opt_gbps_60"], c_cyan),
            (item["opt_gbps_120"], c_green),
        ]
        for j, (v, col) in enumerate(vals):
            bx0 = int(start_x + j * (sub_w + gap))
            bx1 = bx0 + sub_w
            ty = ry(v)
            draw.rounded_rectangle((bx0, ty, bx1, ry1), radius=3, fill=col)
            # Label only 120Hz bars (peak naive & peak TBDR) to avoid crowding
            if j in (1, 3):
                vt = f"{v:.1f}"
                vw = text_width(draw, vt, f_small)
                draw.text((bx0 + (sub_w - vw) / 2, ty - 15), vt, fill=text_hi, font=f_small)

        # Reduction callout pill
        red = item["reduction_pct"]
        pill = f"-{red:.0f}% DRAM"
        pw = text_width(draw, pill, f_label) + 12
        px0 = int(gx - pw / 2)
        py0 = ry1 + 42
        draw.rounded_rectangle((px0, py0, px0 + pw, py0 + 20), radius=6, fill=(28, 56, 46), outline=c_green, width=1)
        draw.text((px0 + 6, py0 + 3), pill, fill=c_green, font=f_label)

        # Scenario name
        lines = item["label"].split("\n")
        for li, line in enumerate(lines):
            lw = text_width(draw, line, f_small)
            draw.text((gx - lw / 2, ry1 + 8 + li * 14), line, fill=text_hi if li == 0 else text_dim, font=f_small)

    draw.text((604, 512), "120 Hz ProMotion doubles DRAM bandwidth vs 60 Hz; memoryless MSAA saves 23.9 GB/s at 120 Hz.", fill=text_dim, font=f_small)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "tbdr-budget.png")
    img.save(out_path, optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    main()
