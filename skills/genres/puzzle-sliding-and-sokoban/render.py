#!/usr/bin/env python3
"""Render media/sokoban.png from Sokoban.swift --dump output."""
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
        exe = os.path.join(td, "sokoban_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(HERE, "Sokoban.swift"),
            os.path.join(HERE, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def draw_box(draw, cx, cy, r, on_goal=False):
    if on_goal:
        fill = (34, 197, 94)
        rim = (187, 247, 208)
        inner = (21, 128, 61)
    else:
        fill = (217, 119, 6)
        rim = (253, 230, 138)
        inner = (146, 64, 14)
    draw.rectangle([cx - r, cy - r, cx + r, cy + r], fill=fill, outline=rim, width=2)
    draw.line([(cx - r + 4, cy - r + 4), (cx + r - 4, cy + r - 4)], fill=inner, width=2)
    draw.line([(cx - r + 4, cy + r - 4), (cx + r - 4, cy - r + 4)], fill=inner, width=2)


def draw_player(draw, cx, cy, r):
    draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(56, 189, 248), outline=(224, 242, 254), width=2)
    draw.ellipse([cx - 5, cy - 5, cx - 2, cy - 2], fill=(15, 23, 42))
    draw.ellipse([cx + 2, cy - 5, cx + 5, cy - 2], fill=(15, 23, 42))


def draw_goal(draw, cx, cy, r):
    pts = [(cx, cy - r), (cx + r, cy), (cx, cy + r), (cx - r, cy)]
    draw.polygon(pts, fill=(30, 64, 80), outline=(52, 211, 153))
    draw.ellipse([cx - 4, cy - 4, cx + 4, cy + 4], fill=(52, 211, 153))


def draw_dead_x(draw, cx, cy, r):
    draw.line([(cx - r, cy - r), (cx + r, cy + r)], fill=(239, 68, 68), width=2)
    draw.line([(cx - r, cy + r), (cx + r, cy - r)], fill=(239, 68, 68), width=2)


def draw_arrow(draw, p0, p1, color, width=3, head=9):
    draw.line([p0, p1], fill=color, width=width)
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    dist = (dx * dx + dy * dy) ** 0.5
    if dist < 1e-3:
        return
    ux, uy = dx / dist, dy / dist
    px, py = -uy, ux
    tip = p1
    left = (tip[0] - ux * head + px * head * 0.5, tip[1] - uy * head + py * head * 0.5)
    right = (tip[0] - ux * head - px * head * 0.5, tip[1] - uy * head - py * head * 0.5)
    draw.polygon([tip, left, right], fill=color)


def draw_board_base(draw, ox, oy, cell, w, h, walls, goals):
    goal_set = {tuple(g) for g in goals}
    for y in range(h):
        for x in range(w):
            x0 = ox + x * cell
            y0 = oy + y * cell
            x1 = x0 + cell - 2
            y1 = y0 + cell - 2
            if walls[y * w + x]:
                draw.rectangle([x0, y0, x1, y1], fill=(71, 85, 105), outline=(100, 116, 139), width=1)
                draw.line([(x0 + 3, y0 + cell // 2), (x1 - 3, y0 + cell // 2)], fill=(51, 65, 85), width=1)
                draw.line([(x0 + cell // 2, y0 + 3), (x0 + cell // 2, y0 + cell // 2)], fill=(51, 65, 85), width=1)
            else:
                draw.rectangle([x0, y0, x1, y1], fill=(28, 37, 54), outline=(45, 58, 82), width=1)
                if (x, y) in goal_set:
                    draw_goal(draw, x0 + cell // 2, y0 + cell // 2, 11)


def main():
    data = run_swift_dump()
    w = data["width"]
    h = data["height"]
    walls = data["walls"]
    goals = data["goals"]
    goal_set = {tuple(g) for g in goals}
    init_boxes = data["initialBoxes"]
    init_player = data["initialPlayer"]
    dead_squares = data["deadSquares"]
    solved_boxes = data["solvedBoxes"]
    solved_player = data["solvedPlayer"]
    player_path = data["playerPath"]
    push_steps = data["pushSteps"]
    moves = data["moves"]

    cell = 56
    board_w = w * cell
    board_h = h * cell
    margin_x = 34
    gap_x = 42
    top_y = 92
    bottom_h = 84

    img_w = margin_x * 2 + board_w * 2 + gap_x
    img_h = top_y + board_h + bottom_h

    img = Image.new("RGB", (img_w, img_h), (15, 23, 42))
    draw = ImageDraw.Draw(img)

    f_title = load_font(22, bold=True)
    f_sub = load_font(13, bold=False)
    f_head = load_font(15, bold=True)
    f_body = load_font(12, bold=False)
    f_badge = load_font(11, bold=True)

    # Title
    draw.text((margin_x, 16), "Sokoban: Static Dead-Square Pruning & Reverse-Pull Generation", fill=(241, 245, 249), font=f_title)
    draw.text(
        (margin_x, 46),
        f"Seeded {w}x{h} board ({len(init_boxes)} boxes) | Optimal A* solution: {len(moves)} moves, {data['pushes']} pushes ({data['statesExpanded']} states expanded)",
        fill=(148, 163, 184),
        font=f_sub,
    )

    # Panel 1 (Left): Initial board + Dead-Square Markers
    lx = margin_x
    draw.text((lx, top_y - 24), "1. Generated Board & Static Dead Squares (Red X)", fill=(248, 250, 252), font=f_head)
    draw_board_base(draw, lx, top_y, cell, w, h, walls, goals)

    for dx_c, dy_c in dead_squares:
        cx = lx + dx_c * cell + cell // 2
        cy = top_y + dy_c * cell + cell // 2
        draw_dead_x(draw, cx, cy, 8)

    for bx, by in init_boxes:
        cx = lx + bx * cell + cell // 2
        cy = top_y + by * cell + cell // 2
        draw_box(draw, cx, cy, 17, on_goal=((bx, by) in goal_set))

    px, py = init_player
    draw_player(draw, lx + px * cell + cell // 2, top_y + py * cell + cell // 2, 15)

    # Panel 2 (Right): Solved State + Numbered Trajectory
    rx = margin_x + board_w + gap_x
    draw.text((rx, top_y - 24), "2. Solved State & Optimal Push Trajectory", fill=(248, 250, 252), font=f_head)
    draw_board_base(draw, rx, top_y, cell, w, h, walls, goals)

    def rcenter(gx, gy):
        return (rx + gx * cell + cell // 2, top_y + gy * cell + cell // 2)

    # Draw player path faint cyan polyline with slight offset on revisit
    visit_count = {}
    pts = []
    for gx, gy in player_path:
        c = visit_count.get((gx, gy), 0)
        visit_count[(gx, gy)] = c + 1
        cx, cy = rcenter(gx, gy)
        jitter = (c % 3 - 1) * 4 if c > 0 else 0
        pts.append((cx + jitter, cy + jitter))
    for i in range(len(pts) - 1):
        draw.line([pts[i], pts[i + 1]], fill=(56, 189, 248), width=2)

    # Precompute lateral & tangential offsets when multiple pushes share the same cell edge
    edge_groups = {}
    for idx, ps in enumerate(push_steps):
        _, fx, fy, tx, ty = ps
        key = tuple(sorted([(fx, fy), (tx, ty)]))
        edge_groups.setdefault(key, []).append(idx)

    push_geom = []
    for idx, ps in enumerate(push_steps):
        _, fx, fy, tx, ty = ps
        p0 = rcenter(fx, fy)
        p1 = rcenter(tx, ty)
        dx, dy = p1[0] - p0[0], p1[1] - p0[1]
        d = max(1.0, (dx * dx + dy * dy) ** 0.5)
        ux, uy = dx / d, dy / d

        key = tuple(sorted([(fx, fy), (tx, ty)]))
        group = edge_groups[key]
        k = group.index(idx)
        n = len(group)

        # Canonical edge direction so opposite-direction pushes get consistent opposite lateral offsets
        ca, cb = key[0], key[1]
        c0, c1 = rcenter(ca[0], ca[1]), rcenter(cb[0], cb[1])
        cdx, cdy = c1[0] - c0[0], c1[1] - c0[1]
        cd = max(1.0, (cdx * cdx + cdy * cdy) ** 0.5)
        perpx, perpy = -cdy / cd, cdx / cd

        lat = (k - (n - 1) / 2.0) * 20.0 if n > 1 else 0.0
        tang = (k - (n - 1) / 2.0) * 6.0 if n > 1 else 0.0
        ox_e, oy_e = perpx * lat, perpy * lat

        a0 = (p0[0] + ux * 8 + ox_e, p0[1] + uy * 8 + oy_e)
        a1 = (p1[0] - ux * 10 + ox_e, p1[1] - uy * 10 + oy_e)
        mx = (p0[0] + p1[0]) / 2.0 + ox_e + ux * tang
        my = (p0[1] + p1[1]) / 2.0 + oy_e + uy * tang
        push_geom.append((idx + 1, a0, a1, mx, my))

    # Draw box push arrows
    for _, a0, a1, _, _ in push_geom:
        draw_arrow(draw, a0, a1, (250, 204, 21), width=3, head=8)

    # Solved boxes (all green on goals)
    for bx, by in solved_boxes:
        cx, cy = rcenter(bx, by)
        draw_box(draw, cx, cy, 17, on_goal=True)

    # Solved player
    spx, spy = solved_player
    draw_player(draw, *rcenter(spx, spy), 14)

    # Push order badges on separated midpoints (drawn last so every number is 100% crisp)
    for order_num, _, _, mx, my in push_geom:
        r_b = 9
        draw.ellipse([mx - r_b, my - r_b, mx + r_b, my + r_b], fill=(15, 23, 42), outline=(250, 204, 21), width=2)
        lbl = str(order_num)
        tw = 6 if len(lbl) == 1 else 12
        draw.text((mx - tw / 2, my - 6), lbl, fill=(254, 240, 138), font=f_badge)

    # Bottom Legend bar
    ly = top_y + board_h + 18
    draw.rectangle([margin_x, ly, img_w - margin_x, img_h - 14], fill=(22, 33, 55), outline=(51, 65, 85), width=1)

    items_x = margin_x + 18
    cy_leg = ly + 26
    draw_box(draw, items_x + 10, cy_leg, 10, on_goal=False)
    draw.text((items_x + 26, cy_leg - 7), "Box", fill=(226, 232, 240), font=f_body)

    items_x += 78
    draw_box(draw, items_x + 10, cy_leg, 10, on_goal=True)
    draw.text((items_x + 26, cy_leg - 7), "Solved Box", fill=(226, 232, 240), font=f_body)

    items_x += 120
    draw_goal(draw, items_x + 10, cy_leg, 9)
    draw.text((items_x + 26, cy_leg - 7), "Goal", fill=(226, 232, 240), font=f_body)

    items_x += 82
    draw_player(draw, items_x + 10, cy_leg, 10)
    draw.text((items_x + 26, cy_leg - 7), "Player", fill=(226, 232, 240), font=f_body)

    items_x += 92
    draw_dead_x(draw, items_x + 10, cy_leg, 7)
    draw.text((items_x + 24, cy_leg - 7), f"Static Dead Square ({len(dead_squares)})", fill=(248, 113, 113), font=f_body)

    items_x += 190
    draw_arrow(draw, (items_x, cy_leg), (items_x + 24, cy_leg), (250, 204, 21), width=3, head=7)
    draw.text((items_x + 30, cy_leg - 7), "Numbered Push Order", fill=(254, 240, 138), font=f_body)

    items_x += 170
    draw.line([(items_x, cy_leg), (items_x + 22, cy_leg)], fill=(56, 189, 248), width=2)
    draw.text((items_x + 28, cy_leg - 7), "Player Path", fill=(125, 211, 252), font=f_body)

    out_dir = os.path.join(HERE, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "sokoban.png")
    img.save(out_path, optimize=True)
    sz = os.path.getsize(out_path)
    print(f"wrote {out_path} ({sz // 1024} KB, {img_w}x{img_h})")


if __name__ == "__main__":
    main()
