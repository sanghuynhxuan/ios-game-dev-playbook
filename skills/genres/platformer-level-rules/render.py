#!/usr/bin/env python3
"""Generates media/platformer.png from PlatformerRules.swift + main.swift --dump."""
import json
import os
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True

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
        exe = os.path.join(td, "plat_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swifts, "-o", exe],
            check=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout)


def render():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = run_swift_dump(skill_dir)

    cols = data["width"]
    rows = data["height"]
    grid_rows = data["rows"]  # top (y=rows-1) to bottom (y=0)

    tile_px = 30
    pad_x = 46
    top_y = 84
    map_w = cols * tile_px
    map_h = rows * tile_px
    W = map_w + pad_x * 2
    H = top_y + map_h + 104

    BG = (14, 19, 29)
    MAP_BG = (20, 27, 41)
    GRID_LINE = (30, 39, 57)
    BORDER = (58, 72, 98)
    TEXT = (234, 240, 250)
    MUTED = (148, 163, 184)

    SOLID_FILL = (72, 88, 118)
    SOLID_TOP = (118, 138, 175)
    SOLID_OUT = (46, 58, 82)
    ONEWAY_FILL = (56, 189, 248)
    ONEWAY_DARK = (20, 118, 168)
    SPIKE_FILL = (244, 88, 114)
    SPIKE_OUT = (166, 38, 62)
    COIN_FILL = (250, 204, 21)
    COIN_INNER = (254, 240, 138)
    CP_FILL = (74, 222, 128)
    GOAL_FILL = (251, 191, 36)
    TRACE_AIR = (250, 176, 56)
    TRACE_GND = (56, 204, 242)

    img = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(img)

    f_title = load_font(22)
    f_sub = load_font(14)
    f_mono = load_font(12, mono=True)
    f_small = load_font(11, mono=True)

    draw.text((pad_x, 16), "Platformer Level Rules: Tile AABB, One-Way Ledges, Hazards & Bot Trajectory", fill=TEXT, font=f_title)
    summary = (
        f"Bot run: {data['time']:.2f}s  |  Jumps: {data['jumpCount']}  |  "
        f"Coins: {data['coins']}/3  |  Checkpoints: {data['checkpoint']}/2  |  Deaths: {data['deaths']}  |  Status: COMPLETED"
    )
    draw.text((pad_x, 46), summary, fill=MUTED, font=f_sub)

    def world_to_px(wx, wy):
        px = pad_x + wx * tile_px
        py = top_y + (rows - wy) * tile_px
        return px, py

    # Map background and subtle tile grid
    draw.rounded_rectangle((pad_x - 2, top_y - 2, pad_x + map_w + 2, top_y + map_h + 2), radius=6, fill=MAP_BG, outline=BORDER, width=2)
    for cx in range(cols + 1):
        px = pad_x + cx * tile_px
        draw.line((px, top_y, px, top_y + map_h), fill=GRID_LINE, width=1)
        if cx % 5 == 0 and cx < cols:
            draw.text((px + 2, top_y + map_h + 6), f"x={cx}", fill=MUTED, font=f_small)
    for cy in range(rows + 1):
        py = top_y + cy * tile_px
        draw.line((pad_x, py, pad_x + map_w, py), fill=GRID_LINE, width=1)
        if cy % 2 == 0 and cy < rows:
            wy = rows - cy
            draw.text((12, py - 6), f"y={wy}", fill=MUTED, font=f_small)

    cp_labels = []
    # Draw tiles
    for r_idx, row_str in enumerate(grid_rows):
        ty = rows - 1 - r_idx
        for tx, ch in enumerate(row_str):
            x0, y1 = world_to_px(tx, ty)
            x1, y0 = world_to_px(tx + 1, ty + 1)
            if ch == "#":
                draw.rectangle((x0 + 1, y0 + 1, x1 - 1, y1 - 1), fill=SOLID_FILL, outline=SOLID_OUT, width=1)
                draw.rectangle((x0 + 1, y0 + 1, x1 - 1, y0 + 5), fill=SOLID_TOP)
            elif ch == "=":
                draw.rounded_rectangle((x0 + 1, y0 + 1, x1 - 1, y0 + 10), radius=3, fill=ONEWAY_FILL, outline=ONEWAY_DARK, width=1)
                draw.line((x0 + 5, y0 + 10, x0 + 5, y0 + 15), fill=ONEWAY_DARK, width=2)
                draw.line((x1 - 5, y0 + 10, x1 - 5, y0 + 15), fill=ONEWAY_DARK, width=2)
            elif ch == "^":
                # 3 sharp spikes per tile
                sw = (x1 - x0) / 3.0
                for k in range(3):
                    sx0 = x0 + k * sw
                    sx1 = sx0 + sw
                    sm = (sx0 + sx1) * 0.5
                    draw.polygon([(sx0 + 1, y1 - 1), (sm, y0 + 9), (sx1 - 1, y1 - 1)], fill=SPIKE_FILL, outline=SPIKE_OUT)
            elif ch == "C":
                cx = (x0 + x1) * 0.5
                cy = (y0 + y1) * 0.5
                draw.ellipse((cx - 8, cy - 8, cx + 8, cy + 8), fill=COIN_FILL, outline=(180, 120, 10), width=2)
                draw.ellipse((cx - 4, cy - 4, cx + 4, cy + 4), fill=COIN_INNER)
            elif ch in ("1", "2", "3", "4", "5", "6", "7", "8", "9"):
                cx = (x0 + x1) * 0.5
                draw.line((cx, y1 - 1, cx, y0 + 3), fill=(210, 224, 240), width=2)
                draw.polygon([(cx + 1, y0 + 4), (cx + 14, y0 + 9), (cx + 1, y0 + 15)], fill=CP_FILL)
                cp_labels.append((ch, x0, y0))
            elif ch == "G":
                cx = (x0 + x1) * 0.5
                draw.line((cx, y1 - 1, cx, y0 - 4), fill=(245, 248, 255), width=3)
                draw.polygon([(cx + 1, y0 - 4), (cx + 17, y0 + 3), (cx + 1, y0 + 11)], fill=GOAL_FILL, outline=(160, 110, 15))
                draw.text((x0 - 4, y0 - 20), "GOAL", fill=GOAL_FILL, font=f_small)

    # Spawn marker
    sx, sy = world_to_px(data["spawn"][0], data["spawn"][1] + 0.45)
    draw.rectangle((sx - 8, sy - 11, sx + 8, sy + 11), outline=(147, 197, 253), width=2)
    draw.text((sx - 18, sy - 27), "START", fill=(147, 197, 253), font=f_small)

    # Bot trajectory (player center y + 0.45)
    trace = data["trace"]
    for i in range(len(trace) - 1):
        p0 = world_to_px(trace[i][0], trace[i][1] + 0.45)
        p1 = world_to_px(trace[i + 1][0], trace[i + 1][1] + 0.45)
        col = TRACE_GND if trace[i][2] > 0.5 else TRACE_AIR
        draw.line((p0, p1), fill=col, width=3)

    # Jump takeoff markers
    for idx, jp in enumerate(data["jumps"], 1):
        jx, jy = world_to_px(jp[0], jp[1] + 0.45)
        draw.ellipse((jx - 5, jy - 5, jx + 5, jy + 5), fill=(255, 255, 255), outline=TRACE_AIR, width=2)

    # Checkpoint labels drawn above trajectory in clear open space with subtle dark pills
    for ch, x0, y0 in cp_labels:
        if ch == "1":
            # Shift CP1 cleanly right of the descending jump arc into open space above the run
            lx, ly = x0 + 22, y0 - 18
        else:
            lx, ly = x0 - 2, y0 - 18
        draw.rounded_rectangle((lx - 4, ly - 2, lx + 25, ly + 13), radius=3, fill=(14, 19, 29), outline=(42, 68, 60), width=1)
        draw.text((lx, ly), f"CP{ch}", fill=CP_FILL, font=f_small)

    # Legend bar at bottom
    ly = top_y + map_h + 36
    draw.rounded_rectangle((pad_x, ly, W - pad_x, ly + 46), radius=8, fill=(20, 27, 41), outline=BORDER, width=1)
    items = [
        ("Solid Tile", SOLID_FILL, "box"),
        ("One-Way Ledge", ONEWAY_FILL, "bar"),
        ("Spike Hazard", SPIKE_FILL, "tri"),
        ("Coin", COIN_FILL, "dot"),
        ("Checkpoint", CP_FILL, "dot"),
        ("Goal Flag", GOAL_FILL, "dot"),
        ("Ground Run", TRACE_GND, "line"),
        ("Jump Arc", TRACE_AIR, "line"),
    ]
    cur_x = pad_x + 16
    cy = ly + 23
    for label, col, shape in items:
        if shape == "box":
            draw.rectangle((cur_x, cy - 6, cur_x + 12, cy + 6), fill=col, outline=SOLID_TOP)
        elif shape == "bar":
            draw.rectangle((cur_x, cy - 3, cur_x + 14, cy + 3), fill=col)
        elif shape == "tri":
            draw.polygon([(cur_x, cy + 6), (cur_x + 6, cy - 6), (cur_x + 12, cy + 6)], fill=col)
        elif shape == "dot":
            draw.ellipse((cur_x + 1, cy - 5, cur_x + 11, cy + 5), fill=col)
        elif shape == "line":
            draw.line((cur_x, cy, cur_x + 16, cy), fill=col, width=3)
        draw.text((cur_x + 20, cy - 7), label, fill=TEXT, font=f_mono)
        cur_x += 20 + len(label) * 7 + 20

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "platformer.png")
    img.save(out_path, format="PNG", optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    render()
