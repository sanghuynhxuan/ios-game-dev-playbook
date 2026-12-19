#!/usr/bin/env python3
"""Generates media/tower-defense.png from TowerDefenseCore.swift + main.swift --dump."""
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
        exe = os.path.join(td, "td_dump")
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
    GRID = (31, 41, 61)
    TEXT = (234, 240, 250)
    MUTED = (148, 163, 184)
    CYAN = (56, 204, 242)
    AMBER = (250, 184, 58)
    CORAL = (244, 92, 118)
    GREEN = (74, 222, 128)
    GOLD = (250, 204, 21)
    INDIGO = (129, 140, 248)
    ROCK = (68, 82, 108)

    img = Image.new("RGBA", (W, H), BG + (255,))
    draw = ImageDraw.Draw(img)

    f_title = load_font(22)
    f_sub = load_font(14)
    f_label = load_font(13)
    f_mono = load_font(12, mono=True)
    f_small = load_font(11, mono=True)

    waves = data["waves"]
    last_w = waves[-1]
    draw.text((28, 16), "Tower Defense Core: Dynamic BFS Mazing, Targeting & 8-Wave Economy", fill=TEXT, font=f_title)
    draw.text(
        (28, 45),
        f"Greedy bot after 8 waves: {last_w['lives']}/20 lives  |  {last_w['towers']} towers  |  "
        f"{last_w['totalTowerDps']:.1f} DPS  |  BFS path rerouted {len(data['initialPath'])} -> {len(data['finalPath'])} cells",
        fill=MUTED,
        font=f_sub,
    )

    left_box = (28, 76, 620, 536)
    right_box = (640, 76, W - 28, 536)
    for box in (left_box, right_box):
        draw.rounded_rectangle(box, radius=10, fill=PANEL, outline=BORDER, width=1)

    # --- LEFT PANEL: Grid Map, Rerouted BFS Path & Tower Ranges ---
    draw.text((left_box[0] + 16, left_box[1] + 12), "Grid Map (14x9): Dynamic Rerouted Path & Tower Ranges", fill=TEXT, font=f_sub)

    gw, gh = data["width"], data["height"]
    cell = 38
    gx0 = left_box[0] + (left_box[2] - left_box[0] - gw * cell) // 2
    gy0 = left_box[1] + 44
    gx1 = gx0 + gw * cell
    gy1 = gy0 + gh * cell

    draw.rectangle((gx0, gy0, gx1, gy1), fill=PLOT_BG, outline=BORDER, width=2)

    def cell_center(x, y):
        return gx0 + (x + 0.5) * cell, gy0 + (y + 0.5) * cell

    # Translucent tower range circles on overlay layer clipped to grid
    overlay = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    odraw = ImageDraw.Draw(overlay)
    lvl_colors = {1: CYAN, 2: INDIGO, 3: GOLD}
    for t in data["towers"]:
        cx, cy = cell_center(t["x"], t["y"])
        r_px = t["range"] * cell
        col = lvl_colors.get(t["level"], CYAN)
        odraw.ellipse((cx - r_px, cy - r_px, cx + r_px, cy + r_px), fill=col + (18,), outline=col + (90,), width=1)

    # Crop overlay to map rect so circles stay neatly inside grid box
    grid_crop = overlay.crop((gx0 + 1, gy0 + 1, gx1 - 1, gy1 - 1))
    img.alpha_composite(grid_crop, dest=(gx0 + 1, gy0 + 1))
    draw = ImageDraw.Draw(img)

    # Grid lines
    for x in range(gw + 1):
        px = gx0 + x * cell
        draw.line((px, gy0, px, gy1), fill=GRID, width=1)
    for y in range(gh + 1):
        py = gy0 + y * cell
        draw.line((gx0, py, gx1, py), fill=GRID, width=1)

    # Rock walls
    for wx, wy in data["walls"]:
        x0, y0 = gx0 + wx * cell + 2, gy0 + wy * cell + 2
        draw.rounded_rectangle((x0, y0, x0 + cell - 4, y0 + cell - 4), radius=4, fill=ROCK, outline=(105, 122, 152), width=1)

    # Initial path (dashed muted)
    init_pts = [cell_center(p[0], p[1]) for p in data["initialPath"]]
    for i in range(len(init_pts) - 1):
        if i % 2 == 0:
            draw.line((init_pts[i], init_pts[i + 1]), fill=(100, 116, 139), width=2)

    # Final dynamic rerouted path (glowing amber)
    final_pts = [cell_center(p[0], p[1]) for p in data["finalPath"]]
    if len(final_pts) >= 2:
        draw.line(final_pts, fill=AMBER, width=4)
        for p in final_pts[1:-1]:
            draw.ellipse((p[0] - 2.5, p[1] - 2.5, p[0] + 2.5, p[1] + 2.5), fill=(255, 232, 160))

    # Spawn and Exit cells
    sx, sy = data["spawn"]
    ex, ey = data["exit"]
    draw.rounded_rectangle((gx0 + sx * cell + 3, gy0 + sy * cell + 3, gx0 + (sx + 1) * cell - 3, gy0 + (sy + 1) * cell - 3),
                           radius=5, fill=(22, 101, 52), outline=GREEN, width=2)
    draw.text((gx0 + sx * cell + 14, gy0 + sy * cell + 11), "S", fill=(235, 255, 240), font=f_sub)

    draw.rounded_rectangle((gx0 + ex * cell + 3, gy0 + ey * cell + 3, gx0 + (ex + 1) * cell - 3, gy0 + (ey + 1) * cell - 3),
                           radius=5, fill=(136, 19, 55), outline=CORAL, width=2)
    draw.text((gx0 + ex * cell + 14, gy0 + ey * cell + 11), "E", fill=(255, 235, 240), font=f_sub)

    # Towers
    for t in data["towers"]:
        tx, ty = t["x"], t["y"]
        col = lvl_colors.get(t["level"], CYAN)
        x0, y0 = gx0 + tx * cell + 4, gy0 + ty * cell + 4
        draw.rounded_rectangle((x0, y0, x0 + cell - 8, y0 + cell - 8), radius=6, fill=(24, 34, 52), outline=col, width=2)
        draw.text((x0 + 6, y0 + 8), f"L{t['level']}", fill=col, font=f_small)

    # Left panel legend
    ly1 = gy1 + 14
    ly2 = gy1 + 36
    litems_row1 = [
        ("Spawn / Exit", GREEN, "box"),
        ("Rock Wall", ROCK, "box"),
        ("Initial Path", (100, 116, 139), "line"),
        ("Rerouted BFS Path", AMBER, "line"),
    ]
    cx = gx0
    for lbl, col, kind in litems_row1:
        if kind == "box":
            draw.rectangle((cx, ly1 - 4, cx + 10, ly1 + 6), fill=col)
        else:
            draw.line((cx, ly1 + 1, cx + 16, ly1 + 1), fill=col, width=3)
        draw.text((cx + 20, ly1 - 5), lbl, fill=TEXT, font=f_small)
        cx += 20 + len(lbl) * 7 + 16

    litems_row2 = [
        ("L1 Tower (21.6 DPS)", CYAN),
        ("L2 Tower (49.3 DPS)", INDIGO),
        ("L3 Tower (98.6 DPS)", GOLD),
    ]
    cx = gx0
    for lbl, col in litems_row2:
        draw.rounded_rectangle((cx, ly2 - 5, cx + 12, ly2 + 7), radius=3, fill=(24, 34, 52), outline=col, width=2)
        draw.text((cx + 18, ly2 - 5), lbl, fill=TEXT, font=f_small)
        cx += 18 + len(lbl) * 7 + 18

    # --- RIGHT PANEL: Wave HP vs Tower DPS & Remaining Lives ---
    draw.text((right_box[0] + 16, right_box[1] + 12), "Wave Total HP (Bars) vs Tower DPS & Lives (Lines)", fill=TEXT, font=f_sub)

    rx0, ry0, rx1, ry1 = right_box[0] + 62, right_box[1] + 46, right_box[2] - 54, right_box[3] - 54
    draw.rectangle((rx0, ry0, rx1, ry1), fill=PLOT_BG, outline=BORDER, width=1)

    max_hp = max(w["totalWaveHp"] for w in waves) * 1.15
    max_dps = max(w["totalTowerDps"] for w in waves) * 1.18
    n_waves = len(waves)

    def wx_center(i):
        return rx0 + (i + 0.5) * (rx1 - rx0) / n_waves

    def wy_hp(hp):
        return ry1 - (hp / max_hp) * (ry1 - ry0)

    def wy_dps(dps):
        return ry1 - (dps / max_dps) * (ry1 - ry0)

    def wy_lives(lv):
        return ry1 - (lv / 22.0) * (ry1 - ry0)

    # Horizontal grid + left HP axis + right Lives axis
    for frac in (0.0, 0.25, 0.5, 0.75, 1.0):
        py = ry1 - frac * (ry1 - ry0)
        draw.line((rx0, py, rx1, py), fill=GRID, width=1)
        hp_val = int(round(frac * max_hp))
        draw.text((right_box[0] + 8, py - 6), f"{hp_val:4d}", fill=CORAL, font=f_small)
    for lv in (0, 5, 10, 15, 20):
        py = wy_lives(lv)
        draw.text((rx1 + 8, py - 6), f"{lv:2d}♥", fill=GREEN, font=f_small)

    # Bars for Wave Total HP
    bar_w = (rx1 - rx0) / n_waves * 0.48
    for i, w in enumerate(waves):
        cx = wx_center(i)
        top_y = wy_hp(w["totalWaveHp"])
        draw.rounded_rectangle((cx - bar_w * 0.5, top_y, cx + bar_w * 0.5, ry1), radius=3, fill=(136, 44, 68), outline=CORAL, width=1)
        draw.text((cx - 10, ry1 + 8), f"W{w['wave']}", fill=MUTED, font=f_small)

    # Tower DPS curve (normalized against max_dps, labelled with values)
    dps_pts = [(wx_center(i), wy_dps(w["totalTowerDps"])) for i, w in enumerate(waves)]
    draw.line(dps_pts, fill=CYAN, width=3)
    for i, (px, py) in enumerate(dps_pts):
        draw.ellipse((px - 4, py - 4, px + 4, py + 4), fill=CYAN, outline=TEXT, width=1)
        if i == 0:
            draw.text((px - 8, py - 20), f"{waves[i]['totalTowerDps']:.0f}", fill=CYAN, font=f_small)
        elif i == 3:
            draw.text((px - 22, py - 20), f"{waves[i]['totalTowerDps']:.0f}", fill=CYAN, font=f_small)
        elif i == 7:
            draw.text((px - 42, py - 18), f"{waves[i]['totalTowerDps']:.0f}", fill=CYAN, font=f_small)

    # Lives curve
    lives_pts = [(wx_center(i), wy_lives(w["lives"])) for i, w in enumerate(waves)]
    draw.line(lives_pts, fill=GREEN, width=2)
    for px, py in lives_pts:
        draw.ellipse((px - 3.5, py - 3.5, px + 3.5, py + 3.5), fill=GREEN)

    # Right legend box placed cleanly in open mid-left space below the lives line
    leg_top = ry0 + 96
    draw.rounded_rectangle((rx0 + 10, leg_top, rx0 + 236, leg_top + 72), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.rectangle((rx0 + 20, leg_top + 10, rx0 + 32, leg_top + 20), fill=(136, 44, 68), outline=CORAL)
    draw.text((rx0 + 40, leg_top + 8), "Wave Total HP (left axis)", fill=TEXT, font=f_small)
    draw.line((rx0 + 20, leg_top + 36, rx0 + 36, leg_top + 36), fill=CYAN, width=3)
    draw.text((rx0 + 40, leg_top + 29), "Total Tower DPS (scaled)", fill=TEXT, font=f_small)
    draw.line((rx0 + 20, leg_top + 56, rx0 + 36, leg_top + 56), fill=GREEN, width=2)
    draw.text((rx0 + 40, leg_top + 49), "Lives Remaining (right axis)", fill=TEXT, font=f_small)

    draw.text(((rx0 + rx1) // 2 - 44, ry1 + 26), "Wave Number (1 to 8)", fill=MUTED, font=f_label)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "tower-defense.png")
    img.convert("RGB").save(out_path, format="PNG", optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    render()
