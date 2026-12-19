#!/usr/bin/env python3
"""Render media/grid-building.png directly from Swift --dump output."""
import json
import os
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.join(HERE, "media")
OUT_PATH = os.path.join(OUT_DIR, "grid-building.png")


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
        exe = os.path.join(td, "grid_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(HERE, "GridBuilding.swift"),
            os.path.join(HERE, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def building_colors(b):
    d = b["def"]
    powered = b["powered"]
    if d == "power_plant":
        return (234, 179, 8), (254, 240, 138), (20, 20, 20)
    if d == "conduit":
        if powered:
            return (56, 189, 248), (186, 230, 253), (12, 24, 38)
        return (100, 116, 139), (148, 163, 184), (241, 245, 249)
    if powered:
        # Powered consumers in crisp emerald/teal tones differentiated slightly by type
        palette = {
            "farm": ((22, 163, 74), (134, 239, 172), (240, 253, 244)),
            "workshop": ((13, 148, 136), (153, 246, 228), (240, 253, 250)),
            "granary": ((34, 197, 94), (187, 247, 208), (15, 23, 42)),
            "house": ((16, 185, 129), (167, 243, 208), (15, 23, 42)),
        }
        return palette.get(d, ((34, 197, 94), (187, 247, 208), (15, 23, 42)))
    # Unpowered consumers in vivid crimson/red
    return (185, 28, 28), (252, 165, 165), (254, 242, 242)


def draw_city_panel(draw, box, title, subtitle, snap, choke_cell, highlight_choke_removed, font_t, font_s, font_xs, font_tiny):
    x0, y0, x1, y1 = box
    draw.rounded_rectangle(box, radius=10, fill=(22, 27, 36), outline=(55, 65, 81), width=1)
    draw.text((x0 + 18, y0 + 14), title, fill=(241, 245, 249), font=font_t)
    draw.text((x0 + 18, y0 + 36), subtitle, fill=(148, 163, 184), font=font_xs)

    gw, gh = snap["width"], snap["height"]
    cell = 44
    gx0 = x0 + (x1 - x0 - gw * cell) // 2
    gy0 = y0 + 66

    water_set = {(p[0], p[1]) for p in snap["water"]}

    # Base grid cells
    for gy in range(gh):
        for gx in range(gw):
            rx0 = gx0 + gx * cell
            ry0 = gy0 + gy * cell
            rx1 = rx0 + cell
            ry1 = ry0 + cell
            if (gx, gy) in water_set:
                fill = (29, 78, 216)
                out = (59, 130, 246)
            else:
                fill = (15, 20, 28)
                out = (38, 48, 63)
            draw.rectangle((rx0, ry0, rx1, ry1), fill=fill, outline=out, width=1)

    # River vertical label
    draw.text((gx0 + 6, gy0 + 14), "RIV", fill=(191, 219, 254), font=font_tiny)

    # Draw buildings
    for b in snap["buildings"]:
        fill, border, text_col = building_colors(b)
        cells = [(p[0], p[1]) for p in b["cells"]]
        cell_set = set(cells)

        if b["def"] == "conduit":
            cx, cy = cells[0]
            rx0 = gx0 + cx * cell + 9
            ry0 = gy0 + cy * cell + 9
            rx1 = gx0 + (cx + 1) * cell - 9
            ry1 = gy0 + (cy + 1) * cell - 9
            draw.rounded_rectangle((rx0, ry0, rx1, ry1), radius=5, fill=fill, outline=border, width=2)
            # Highlight choke conduit before demolition
            if not highlight_choke_removed and [cx, cy] == choke_cell:
                draw.rectangle(
                    (gx0 + cx * cell + 2, gy0 + cy * cell + 2, gx0 + (cx + 1) * cell - 2, gy0 + (cy + 1) * cell - 2),
                    outline=(251, 146, 60),
                    width=2,
                )
            continue

        # Fill each cell and bridge internal seams so multi-cell shapes read as unified polygons
        for cx, cy in cells:
            pad_l = 0 if (cx - 1, cy) in cell_set else 2
            pad_r = 0 if (cx + 1, cy) in cell_set else 2
            pad_t = 0 if (cx, cy - 1) in cell_set else 2
            pad_b = 0 if (cx, cy + 1) in cell_set else 2
            rx0 = gx0 + cx * cell + pad_l
            ry0 = gy0 + cy * cell + pad_t
            rx1 = gx0 + (cx + 1) * cell - pad_r
            ry1 = gy0 + (cy + 1) * cell - pad_b
            draw.rectangle((rx0, ry0, rx1, ry1), fill=fill)

        # Draw crisp outer perimeter segments around arbitrary shapes (including L-shapes!)
        for cx, cy in cells:
            rx0 = gx0 + cx * cell + 2
            ry0 = gy0 + cy * cell + 2
            rx1 = gx0 + (cx + 1) * cell - 2
            ry1 = gy0 + (cy + 1) * cell - 2
            if (cx, cy - 1) not in cell_set:
                draw.line([(rx0, ry0), (rx1, ry0)], fill=border, width=2)
            if (cx, cy + 1) not in cell_set:
                draw.line([(rx0, ry1), (rx1, ry1)], fill=border, width=2)
            if (cx - 1, cy) not in cell_set:
                draw.line([(rx0, ry0), (rx0, ry1)], fill=border, width=2)
            if (cx + 1, cy) not in cell_set:
                draw.line([(rx1, ry0), (rx1, ry1)], fill=border, width=2)

        # Label inside top-most anchor cell
        min_x = min(c[0] for c in cells)
        min_y = min(c[1] for c in cells)
        short_map = {
            "power_plant": "PLANT",
            "farm": "FARM",
            "workshop": "L-SHOP",
            "granary": "GRANARY",
            "house": "HOUSE",
        }
        lbl = short_map.get(b["def"], b["def"].upper())
        lx = gx0 + min_x * cell + 6
        ly = gy0 + min_y * cell + 7
        draw.text((lx, ly), lbl, fill=text_col, font=font_tiny)

        # Status badge (PWR / OUT) or synergy badge (+N)
        if b["bonus"] > 0:
            badge = f"+{b['bonus']}"
            bx = gx0 + min_x * cell + 6
            by = gy0 + min_y * cell + 23
            bw = 28
            draw.rounded_rectangle((bx, by, bx + bw, by + 15), radius=4, fill=(15, 23, 42), outline=(250, 204, 21), width=1)
            draw.text((bx + 4, by + 1), badge, fill=(250, 204, 21), font=font_tiny)
        elif b["requiresPower"]:
            status = "PWR" if b["powered"] else "OUT"
            bx = gx0 + min_x * cell + 6
            by = gy0 + min_y * cell + 23
            col_bg = (6, 78, 59) if b["powered"] else (127, 29, 29)
            draw.rounded_rectangle((bx, by, bx + 32, by + 15), radius=4, fill=col_bg)
            draw.text((bx + 4, by + 1), status, fill=(255, 255, 255), font=font_tiny)

    # Mark demolished choke cell with bright X on right panel
    if highlight_choke_removed:
        cx, cy = choke_cell
        rx0 = gx0 + cx * cell + 4
        ry0 = gy0 + cy * cell + 4
        rx1 = gx0 + (cx + 1) * cell - 4
        ry1 = gy0 + (cy + 1) * cell - 4
        draw.rectangle((rx0, ry0, rx1, ry1), fill=(45, 20, 24), outline=(251, 146, 60), width=2)
        draw.line([(rx0 + 6, ry0 + 6), (rx1 - 6, ry1 - 6)], fill=(251, 146, 60), width=3)
        draw.line([(rx1 - 6, ry0 + 6), (rx0 + 6, ry1 - 6)], fill=(251, 146, 60), width=3)

    # Coordinate axis ticks (X across bottom, Y along left)
    for gx in range(gw):
        draw.text((gx0 + gx * cell + 17, gy0 + gh * cell + 5), str(gx), fill=(100, 116, 139), font=font_tiny)
    for gy in range(gh):
        draw.text((gx0 - 15, gy0 + gy * cell + 15), str(gy), fill=(100, 116, 139), font=font_tiny)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    data = fetch_swift_data()

    W, H = 1220, 610
    img = Image.new("RGB", (W, H), (13, 17, 23))
    draw = ImageDraw.Draw(img)

    font_h1 = load_font(22, bold=True)
    font_sub = load_font(14, bold=False)
    font_t = load_font(16, bold=True)
    font_s = load_font(13, bold=True)
    font_xs = load_font(12, bold=False)
    font_tiny = load_font(11, bold=True)

    draw.text((28, 16), "Multi-Cell Grid Placement, Interlocking L-Shapes & Power BFS", fill=(248, 250, 252), font=font_h1)
    draw.text((28, 44), "Rotated 2x3 granaries, interlocking L-buildings, river/neighbor synergy badges (+N), and live BFS power cut on demolish.", fill=(148, 163, 184), font=font_sub)

    draw_city_panel(
        draw,
        (24, 74, 598, 560),
        "Before: Full Conduit Spine Connected",
        "7/7 consumers powered (orange box = choke conduit at (6,3))",
        data["before"],
        data["choke"],
        False,
        font_t, font_s, font_xs, font_tiny,
    )

    draw_city_panel(
        draw,
        (622, 74, 1196, 560),
        "After: Choke Conduit (6,3) Demolished",
        "4/7 west consumers stay powered; 3/7 east subgraph cut immediately",
        data["after"],
        data["choke"],
        True,
        font_t, font_s, font_xs, font_tiny,
    )

    # Bottom shared legend bar
    legend_items = [
        ((234, 179, 8), "Power Plant (source)"),
        ((56, 189, 248), "Powered Conduit"),
        ((100, 116, 139), "Unpowered Conduit"),
        ((22, 163, 74), "Powered Consumer"),
        ((185, 28, 28), "Unpowered Consumer"),
        ((29, 78, 216), "River (+10 Farm/tile)"),
        ((250, 204, 21), "+N Synergy Badge"),
    ]
    lx = 32
    ly = 576
    for col, label in legend_items:
        draw.rounded_rectangle((lx, ly + 1, lx + 14, ly + 15), radius=3, fill=col)
        draw.text((lx + 20, ly), label, fill=(203, 213, 225), font=font_xs)
        bbox = draw.textbbox((0, 0), label, font=font_xs)
        lx += 36 + (bbox[2] - bbox[0])

    img.save(OUT_PATH, format="PNG", optimize=True)
    kb = os.path.getsize(OUT_PATH) / 1024.0
    print(f"wrote {OUT_PATH} ({kb:.1f} KB)")


if __name__ == "__main__":
    main()
