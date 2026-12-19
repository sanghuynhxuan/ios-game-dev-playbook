#!/usr/bin/env python3
"""Generates media/runner.png from EndlessRunnerSpawner.swift + main.swift --dump."""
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
        exe = os.path.join(td, "runner_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swifts, "-o", exe],
            check=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout)


def render():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = run_swift_dump(skill_dir)

    W, H = 1200, 640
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

    img = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(img)

    f_title = load_font(22)
    f_sub = load_font(14)
    f_label = load_font(13)
    f_mono = load_font(12, mono=True)
    f_small = load_font(11, mono=True)

    draw.text((28, 16), "Endless Runner Spawner: Solvable 3-Lane Corridor & Difficulty/Speed Ramp", fill=TEXT, font=f_title)
    draw.text(
        (28, 45),
        f"1000m seeded run: {data['totalRows']} rows  |  Lookahead bot: {data['botDistance']:.0f}m survived, "
        f"{data['botCoins']} coins, {data['botSwitches']} lane switches  |  0 impossible transitions",
        fill=MUTED,
        font=f_sub,
    )

    # --- TOP PANEL: 3-Lane Corridor Strip (0..240m) ---
    top_box = (28, 76, W - 28, 326)
    draw.rounded_rectangle(top_box, radius=10, fill=PANEL, outline=BORDER, width=1)
    draw.text((top_box[0] + 16, top_box[1] + 10), "Generated 3-Lane Corridor Strip (first 240 m) with Lookahead Bot Trajectory", fill=TEXT, font=f_sub)

    tx0, ty0, tx1, ty1 = top_box[0] + 74, top_box[1] + 38, top_box[2] - 24, top_box[3] - 58
    draw.rectangle((tx0, ty0, tx1, ty1), fill=PLOT_BG, outline=BORDER, width=1)

    strip_max_z = float(data["stripMaxZ"])
    lane_h = (ty1 - ty0) / 3.0

    def z_to_x(z):
        return tx0 + (z / strip_max_z) * (tx1 - tx0)

    def lane_to_y(lane):
        return ty0 + (lane + 0.5) * lane_h

    # Lane dividers and labels
    lane_names = ["Lane 0", "Lane 1", "Lane 2"]
    for i in range(3):
        if i > 0:
            ly = ty0 + i * lane_h
            draw.line((tx0, ly, tx1, ly), fill=(46, 58, 82), width=1)
        draw.text((top_box[0] + 14, lane_to_y(i) - 7), lane_names[i], fill=MUTED, font=f_mono)

    # Distance ticks every 40m
    for dm in range(0, int(strip_max_z) + 1, 40):
        px = z_to_x(dm)
        draw.line((px, ty0, px, ty1), fill=GRID, width=1)
        draw.text((px - 10, ty1 + 6), f"{dm}m", fill=MUTED, font=f_small)

    # Chunk difficulty underlines
    diff_colors = {"easy": GREEN, "medium": AMBER, "hard": CORAL}
    chunks = {}
    for row in data["stripRows"]:
        cid = row["chunkId"]
        if cid not in chunks:
            chunks[cid] = [row["z"], row["z"], row["difficulty"]]
        else:
            chunks[cid][1] = max(chunks[cid][1], row["z"])
    for cid, (z0, z1, diff) in chunks.items():
        cx0 = max(tx0 + 2, z_to_x(z0) - 6)
        cx1 = min(tx1 - 2, z_to_x(z1) + 6)
        draw.rectangle((cx0, ty1 - 4, cx1, ty1 - 1), fill=diff_colors.get(diff, MUTED))

    # Obstacles and coins
    for row in data["stripRows"]:
        rx = z_to_x(row["z"])
        for lane, cell in enumerate(row["cells"]):
            ry = lane_to_y(lane)
            if cell == "barrier":
                draw.rounded_rectangle((rx - 6, ry - 14, rx + 6, ry + 14), radius=3, fill=CORAL, outline=(150, 34, 56), width=1)
            elif cell == "coin":
                draw.ellipse((rx - 5, ry - 5, rx + 5, ry + 5), fill=GOLD, outline=(168, 118, 12), width=1)

    # Bot trajectory
    pts = [(z_to_x(p[0]), lane_to_y(p[1])) for p in data["stripTrace"]]
    if len(pts) >= 2:
        draw.line(pts, fill=CYAN, width=3)

    # Top panel legend
    leg_y = ty1 + 30
    leg_items = [
        ("Barrier", CORAL, "box"),
        ("Coin", GOLD, "dot"),
        ("Lookahead Bot Path", CYAN, "line"),
        ("Easy Chunk", GREEN, "bar"),
        ("Medium Chunk", AMBER, "bar"),
        ("Hard Chunk", CORAL, "bar"),
    ]
    lx = tx0
    for label, col, kind in leg_items:
        if kind == "box":
            draw.rectangle((lx, leg_y - 5, lx + 10, leg_y + 5), fill=col)
        elif kind == "dot":
            draw.ellipse((lx, leg_y - 5, lx + 10, leg_y + 5), fill=col)
        elif kind == "line":
            draw.line((lx, leg_y, lx + 16, leg_y), fill=col, width=3)
        elif kind == "bar":
            draw.rectangle((lx, leg_y - 2, lx + 14, leg_y + 2), fill=col)
        draw.text((lx + 20, leg_y - 7), label, fill=TEXT, font=f_mono)
        lx += 20 + len(label) * 7 + 26

    # --- BOTTOM PANEL: Speed Ramp & Difficulty Weights vs Distance (0..1000m) ---
    bot_box = (28, 344, W - 28, H - 22)
    draw.rounded_rectangle(bot_box, radius=10, fill=PANEL, outline=BORDER, width=1)
    draw.text((bot_box[0] + 16, bot_box[1] + 10), "Speed Ramp (m/s, Left Axis) & Chunk Difficulty Weights (%, Right Axis) vs Distance", fill=TEXT, font=f_sub)

    bx0, by0, bx1, by1 = bot_box[0] + 68, bot_box[1] + 40, bot_box[2] - 72, bot_box[3] - 44
    draw.rectangle((bx0, by0, bx1, by1), fill=PLOT_BG, outline=BORDER, width=1)

    def bx(d):
        return bx0 + (d / 1000.0) * (bx1 - bx0)

    def by_speed(v):
        # 10..32 m/s
        u = (v - 10.0) / 22.0
        return by1 - u * (by1 - by0)

    def by_weight(w):
        # 0..1.0
        return by1 - w * (by1 - by0)

    # Grid & ticks
    for d in range(0, 1001, 200):
        px = bx(d)
        draw.line((px, by0, px, by1), fill=GRID, width=1)
        draw.text((px - 14, by1 + 6), f"{d}m", fill=MUTED, font=f_small)
    draw.text(((bx0 + bx1) // 2 - 48, by1 + 23), "Run Distance (m)", fill=MUTED, font=f_label)

    # Left axis: Speed ticks
    for v in (12, 16, 20, 24, 28):
        py = by_speed(v)
        draw.line((bx0, py, bx1, py), fill=GRID, width=1)
        draw.text((bx0 - 44, py - 6), f"{v} m/s", fill=AMBER, font=f_small)

    # Right axis: Weight ticks
    for pct in (0, 25, 50, 75, 100):
        py = by_weight(pct / 100.0)
        draw.text((bx1 + 8, py - 6), f"{pct}%", fill=MUTED, font=f_small)

    # Vertical dashed clamp line at 800m
    x800 = bx(800.0)
    for yy in range(by0, by1, 10):
        draw.line((x800, yy, x800, min(by1, yy + 5)), fill=(100, 116, 139), width=1)
    draw.text((x800 + 6, by0 + 6), "maxSpeed clamp (800m)", fill=MUTED, font=f_small)

    curve = data["curve"]
    spd_pts = [(bx(c["d"]), by_speed(c["speed"])) for c in curve]
    easy_pts = [(bx(c["d"]), by_weight(c["easy"])) for c in curve]
    med_pts = [(bx(c["d"]), by_weight(c["medium"])) for c in curve]
    hard_pts = [(bx(c["d"]), by_weight(c["hard"])) for c in curve]

    draw.line(easy_pts, fill=GREEN, width=2)
    draw.line(med_pts, fill=CYAN, width=2)
    draw.line(hard_pts, fill=CORAL, width=2)
    draw.line(spd_pts, fill=AMBER, width=3)

    # Bottom panel legend box
    draw.rounded_rectangle((bx0 + 14, by0 + 10, bx0 + 340, by0 + 60), radius=6, fill=(14, 19, 30), outline=BORDER, width=1)
    draw.line((bx0 + 24, by0 + 24, bx0 + 46, by0 + 24), fill=AMBER, width=3)
    draw.text((bx0 + 54, by0 + 17), "Speed (12->28 m/s)", fill=TEXT, font=f_small)
    draw.line((bx0 + 190, by0 + 24, bx0 + 212, by0 + 24), fill=GREEN, width=2)
    draw.text((bx0 + 220, by0 + 17), "Easy weight", fill=TEXT, font=f_small)
    draw.line((bx0 + 24, by0 + 44, bx0 + 46, by0 + 44), fill=CYAN, width=2)
    draw.text((bx0 + 54, by0 + 37), "Medium weight", fill=TEXT, font=f_small)
    draw.line((bx0 + 190, by0 + 44, bx0 + 212, by0 + 44), fill=CORAL, width=2)
    draw.text((bx0 + 220, by0 + 37), "Hard weight", fill=TEXT, font=f_small)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "runner.png")
    img.save(out_path, format="PNG", optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    render()
