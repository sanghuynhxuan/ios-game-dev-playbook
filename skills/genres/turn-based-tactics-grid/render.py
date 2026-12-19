#!/usr/bin/env python3
"""Render media/tactics.png from TacticsGrid.swift --dump output."""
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
        exe = os.path.join(td, "tactics_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(HERE, "TacticsGrid.swift"),
            os.path.join(HERE, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def lerp_color(c1, c2, t):
    t = max(0.0, min(1.0, float(t)))
    return tuple(int(round(a + (b - a) * t)) for a, b in zip(c1, c2))


def draw_dashed_line(draw, p0, p1, color, width=3, dash=9, gap=6):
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
        draw.line(
            [(x0 + ux * d, y0 + uy * d), (x0 + ux * d2, y0 + uy * d2)],
            fill=color,
            width=width,
        )
        d += dash + gap


def draw_arrow(draw, p0, p1, color, width=4, head=11):
    draw.line([p0, p1], fill=color, width=width)
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    dist = (dx * dx + dy * dy) ** 0.5
    if dist < 1e-3:
        return
    ux, uy = dx / dist, dy / dist
    px, py = -uy, ux
    tip = p1
    left = (tip[0] - ux * head + px * head * 0.55, tip[1] - uy * head + py * head * 0.55)
    right = (tip[0] - ux * head - px * head * 0.55, tip[1] - uy * head - py * head * 0.55)
    draw.polygon([tip, left, right], fill=color)


def draw_shield(draw, cx, cy, r, full_cover):
    pts = [
        (cx, cy - r),
        (cx + r * 0.85, cy - r * 0.45),
        (cx + r * 0.65, cy + r * 0.5),
        (cx, cy + r),
        (cx - r * 0.65, cy + r * 0.5),
        (cx - r * 0.85, cy - r * 0.45),
    ]
    if full_cover:
        draw.polygon(pts, fill=(56, 189, 248), outline=(224, 242, 254))
    else:
        draw.polygon(pts, fill=(30, 58, 95), outline=(56, 189, 248))
        # Fill left half for half cover
        left_pts = [
            (cx, cy - r),
            (cx, cy + r),
            (cx - r * 0.65, cy + r * 0.5),
            (cx - r * 0.85, cy - r * 0.45),
        ]
        draw.polygon(left_pts, fill=(56, 189, 248))


def main():
    data = run_swift_dump()
    w_cells = data["width"]
    h_cells = data["height"]
    tiles = data["tiles"]
    units = data["units"]
    evals = {(e["x"], e["y"]): e for e in data["evals"]}
    chosen = (data["chosenX"], data["chosenY"])
    shot = data.get("shot")

    scores = [e["score"] for e in data["evals"]]
    min_s, max_s = min(scores), max(scores)
    span = max(1e-6, max_s - min_s)

    cell = 62
    margin_l = 44
    margin_t = 96
    grid_w = w_cells * cell
    grid_h = h_cells * cell
    side_w = 276
    img_w = margin_l + grid_w + 24 + side_w + 24
    img_h = margin_t + grid_h + 44

    unit_cells = {(u["x"], u["y"]) for u in units}

    bg = (15, 23, 42)
    img = Image.new("RGB", (img_w, img_h), bg)
    draw = ImageDraw.Draw(img)

    f_title = load_font(22, bold=True)
    f_sub = load_font(13, bold=False)
    f_head = load_font(15, bold=True)
    f_body = load_font(13, bold=False)
    f_small = load_font(11, bold=True)
    f_tiny = load_font(10, bold=False)

    # Header
    draw.text((margin_l, 16), "Turn-Based Tactics Grid: Cover, Reach & AI Tile Scoring", fill=(241, 245, 249), font=f_title)
    draw.text(
        (margin_l, 46),
        "Active unit B1 (4 MP, range 5): blue/amber heatmap shows reachable tile utility; shields show directional cover",
        fill=(148, 163, 184),
        font=f_sub,
    )

    # Coordinate labels (clear 18 px below subtitle)
    for x in range(w_cells):
        cx = margin_l + x * cell + cell // 2
        draw.text((cx - 4, margin_t - 20), str(x), fill=(100, 116, 139), font=f_small)
    for y in range(h_cells):
        cy = margin_t + y * cell + cell // 2
        draw.text((margin_l - 22, cy - 6), str(y), fill=(100, 116, 139), font=f_small)

    # Draw grid tiles
    for y in range(h_cells):
        for x in range(w_cells):
            tk = tiles[y * w_cells + x]
            x0 = margin_l + x * cell
            y0 = margin_t + y * cell
            x1 = x0 + cell - 2
            y1 = y0 + cell - 2

            if tk == 0:  # plain
                base = (30, 41, 59)
            elif tk == 1:  # forest
                base = (24, 62, 46)
            elif tk == 2:  # halfWall
                base = (71, 85, 105)
            else:  # fullWall
                base = (51, 65, 85)

            if (x, y) in evals:
                ev = evals[(x, y)]
                norm = (ev["score"] - min_s) / span
                # Blend from cool reachable blue to warm gold for highest utility tiles
                if norm < 0.55:
                    heat = lerp_color((30, 64, 118), (37, 99, 200), norm / 0.55)
                else:
                    heat = lerp_color((37, 99, 200), (234, 179, 8), (norm - 0.55) / 0.45)
                fill = lerp_color(base, heat, 0.72)
                draw.rectangle([x0, y0, x1, y1], fill=fill, outline=(96, 165, 250), width=1)
            else:
                draw.rectangle([x0, y0, x1, y1], fill=base, outline=(51, 65, 85), width=1)

            # Terrain motifs (placed cleanly in lower-left so top-left score pills never overlap)
            if tk == 1:  # forest trees
                draw.ellipse([x0 + 6, y1 - 24, x0 + 18, y1 - 12], fill=(34, 139, 84))
                draw.ellipse([x0 + 14, y1 - 19, x0 + 26, y1 - 7], fill=(22, 101, 52))
                if (x, y) not in evals:
                    draw.text((x0 + 30, y1 - 16), "2 MP", fill=(134, 239, 172), font=f_tiny)
            elif tk == 2:  # halfWall sandbags
                draw.rectangle([x0 + 6, y0 + 24, x1 - 6, y1 - 14], fill=(148, 163, 184), outline=(203, 213, 225))
                draw.text((x0 + 13, y0 + 7), "HALF", fill=(226, 232, 240), font=f_tiny)
            elif tk == 3:  # fullWall masonry
                draw.rectangle([x0 + 4, y0 + 4, x1 - 4, y1 - 4], fill=(100, 116, 139), outline=(203, 213, 225), width=2)
                draw.line([(x0 + 4, y0 + 4), (x1 - 4, y1 - 4)], fill=(71, 85, 105), width=2)
                draw.text((x0 + 11, y0 + 24), "WALL", fill=(248, 250, 252), font=f_small)

            # Reachable score pill (skipped on tiles occupied by a unit so it never touches unit ring) + cover shield
            if (x, y) in evals:
                ev = evals[(x, y)]
                if (x, y) not in unit_cells:
                    score_txt = f"{ev['score']:+.0f}"
                    sb = draw.textbbox((0, 0), score_txt, font=f_tiny)
                    sw = sb[2] - sb[0]
                    sh = sb[3] - sb[1]
                    is_top = (ev["score"] - min_s) / span > 0.72
                    pill_bg = (250, 204, 21) if is_top else (15, 23, 42)
                    txt_col = (15, 23, 42) if is_top else (226, 232, 240)
                    draw.rectangle([x0 + 3, y0 + 3, x0 + 9 + sw, y0 + 7 + sh], fill=pill_bg)
                    draw.text((x0 + 6, y0 + 4), score_txt, fill=txt_col, font=f_tiny)
                if ev["coverDirLevel"] > 0 and (x, y) not in unit_cells:
                    draw_shield(draw, x1 - 12, y1 - 13, 7, full_cover=(ev["coverDirLevel"] == 2))

    # Highlight chosen destination tile
    cx0 = margin_l + chosen[0] * cell
    cy0 = margin_t + chosen[1] * cell
    draw.rectangle([cx0 + 1, cy0 + 1, cx0 + cell - 3, cy0 + cell - 3], outline=(250, 204, 21), width=3)

    # Helper for cell center
    def center(gx, gy):
        return (margin_l + gx * cell + cell // 2, margin_t + gy * cell + cell // 2)

    # Actor start -> chosen destination arrow
    actor = [u for u in units if u["id"] == data["actorID"]][0]
    p_start = center(actor["x"], actor["y"])
    p_dest = center(chosen[0], chosen[1])
    draw_arrow(draw, (p_start[0] + 10, p_start[1] - 4), (p_dest[0] - 8, p_dest[1] + 4), (250, 204, 21), width=4, head=12)

    # Firing line from chosen tile to target
    if shot is not None:
        p_from = center(shot["fromX"], shot["fromY"])
        p_to = center(shot["toX"], shot["toY"])
        draw_dashed_line(draw, p_from, p_to, (248, 113, 113), width=3, dash=10, gap=6)
        mid = ((p_from[0] + p_to[0]) / 2, (p_from[1] + p_to[1]) / 2 - 18)
        tag = f"{int(round(shot['hitChance'] * 100))}% HIT"
        if shot["lethal"]:
            tag += " (LETHAL)"
        elif shot["flanked"]:
            tag += " (FLANK)"
        bbox = draw.textbbox((0, 0), tag, font=f_small)
        tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
        bx0, by0 = mid[0] - tw / 2 - 6, mid[1] - 3
        draw.rectangle([bx0, by0, bx0 + tw + 12, by0 + th + 6], fill=(127, 29, 29), outline=(248, 113, 113), width=1)
        draw.text((bx0 + 6, by0 + 3), tag, fill=(254, 226, 226), font=f_small)

    # Draw units
    for u in units:
        ux, uy = center(u["x"], u["y"])
        r = 18
        if u["team"] == "blue":
            fill = (37, 99, 235)
            rim = (191, 219, 254)
        else:
            fill = (220, 38, 38)
            rim = (254, 202, 202)
        draw.ellipse([ux - r, uy - r, ux + r, uy + r], fill=fill, outline=rim, width=2)
        draw.text((ux - 9, uy - 8), u["name"], fill=(255, 255, 255), font=f_small)
        # HP bar underneath
        bar_w = 36
        bar_h = 5
        bx = ux - bar_w // 2
        by = uy + r + 3
        draw.rectangle([bx, by, bx + bar_w, by + bar_h], fill=(15, 23, 42), outline=(148, 163, 184))
        hp_frac = max(0.0, min(1.0, u["hp"] / max(1, u["maxHP"])))
        hp_col = (74, 222, 128) if hp_frac > 0.45 else (251, 146, 60)
        draw.rectangle([bx + 1, by + 1, bx + 1 + int((bar_w - 2) * hp_frac), by + bar_h - 1], fill=hp_col)

    # Right side legend & decision breakdown panel
    px = margin_l + grid_w + 24
    py = margin_t
    draw.rectangle([px, py, px + side_w, py + grid_h], fill=(22, 33, 55), outline=(51, 65, 85), width=1)

    y_cur = py + 16
    draw.text((px + 14, y_cur), "Legend", fill=(241, 245, 249), font=f_head)
    y_cur += 26

    legend_items = [
        ((30, 41, 59), "Plain tile (1 MP)"),
        ((24, 62, 46), "Forest tile (2 MP)"),
        ((148, 163, 184), "Half wall (25% cover, LOS ok)"),
        ((100, 116, 139), "Full wall (50% cover, blocks LOS)"),
        ((37, 99, 200), "Reachable tile (low score)"),
        ((234, 179, 8), "Best AI tile (high score)"),
    ]
    for col, label in legend_items:
        draw.rectangle([px + 14, y_cur + 2, px + 30, y_cur + 16], fill=col, outline=(148, 163, 184))
        draw.text((px + 38, y_cur + 1), label, fill=(203, 213, 225), font=f_body)
        y_cur += 24

    y_cur += 8
    draw_shield(draw, px + 22, y_cur + 8, 7, full_cover=False)
    draw.text((px + 38, y_cur + 1), "Half cover vs enemy (-25%)", fill=(203, 213, 225), font=f_body)
    y_cur += 24
    draw_shield(draw, px + 22, y_cur + 8, 7, full_cover=True)
    draw.text((px + 38, y_cur + 1), "Full cover vs enemy (-50%)", fill=(203, 213, 225), font=f_body)
    y_cur += 32

    draw.line([(px + 14, y_cur), (px + side_w - 14, y_cur)], fill=(51, 65, 85), width=1)
    y_cur += 14

    draw.text((px + 14, y_cur), "AI Choice Breakdown", fill=(250, 204, 21), font=f_head)
    y_cur += 24
    best_ev = evals[chosen]
    lines = [
        f"Move: ({actor['x']},{actor['y']}) -> ({chosen[0]},{chosen[1]}) ({best_ev['moveCost']} MP)",
        f"Total score: {best_ev['score']:+.1f}",
        f"  Cover bonus:   +{best_ev['coverScore']:.1f}",
        f"  Offense score: +{best_ev['offenseScore']:.1f}",
        f"  Threat cost:   -{best_ev['threatPenalty']:.1f}",
    ]
    if shot is not None:
        cov_str = ["None", "Half (-25%)", "Full (-50%)"][shot["coverLevel"]]
        lines.append(f"Target: {shot['targetName']} ({int(round(shot['hitChance']*100))}% hit)")
        lines.append(f"Target cover: {cov_str}")
        if shot["lethal"]:
            lines.append("Priority: Lethal kill bonus")
    for line in lines:
        draw.text((px + 14, y_cur), line, fill=(226, 232, 240), font=f_body)
        y_cur += 20

    # Footer note
    draw.text(
        (margin_l, img_h - 28),
        "Generated from TacticsGrid.swift --dump (deterministic weighted BFS + Bresenham LOS + AI tile utility)",
        fill=(100, 116, 139),
        font=f_tiny,
    )

    out_dir = os.path.join(HERE, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "tactics.png")
    img.save(out_path, optimize=True)
    sz = os.path.getsize(out_path)
    print(f"wrote {out_path} ({sz // 1024} KB, {img_w}x{img_h})")


if __name__ == "__main__":
    main()
