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
        exe = os.path.join(td, "trails_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(skill_dir, "TrailRibbon.swift"),
            os.path.join(skill_dir, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def map_bounds(points_xy, box, pad_frac=0.12):
    xs = [p[0] for p in points_xy]
    ys = [p[1] for p in points_xy]
    min_x, max_x = min(xs), max(xs)
    min_y, max_y = min(ys), max(ys)
    dx = max(max_x - min_x, 1e-4)
    dy = max(max_y - min_y, 1e-4)
    min_x -= dx * pad_frac
    max_x += dx * pad_frac
    min_y -= dy * pad_frac
    max_y += dy * pad_frac
    dx = max_x - min_x
    dy = max_y - min_y

    bx0, by0, bx1, by1 = box
    bw = bx1 - bx0
    bh = by1 - by0
    scale = min(bw / dx, bh / dy)
    cx = 0.5 * (min_x + max_x)
    cy = 0.5 * (min_y + max_y)
    pcx = 0.5 * (bx0 + bx1)
    pcy = 0.5 * (by0 + by1)

    def to_px(x, y):
        px = pcx + (x - cx) * scale
        py = pcy - (y - cy) * scale
        return (px, py)

    return to_px, scale


def draw_grid(draw, box, step=40, color=(32, 38, 52)):
    x0, y0, x1, y1 = box
    for x in range(x0, x1 + 1, step):
        draw.line([(x, y0), (x, y1)], fill=color, width=1)
    for y in range(y0, y1 + 1, step):
        draw.line([(x0, y), (x1, y)], fill=color, width=1)


def main():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = fetch_swift_dump(skill_dir)

    W, H = 1200, 560
    bg = (15, 19, 28)
    panel_bg = (21, 27, 39)
    border = (52, 63, 84)
    fg = (232, 238, 248)
    muted = (154, 168, 192)

    img = Image.new("RGBA", (W, H), bg + (255,))
    draw = ImageDraw.Draw(img, "RGBA")

    f_title = load_font(22, bold=True)
    f_sub = load_font(15, bold=True)
    f_body = load_font(13, bold=False)
    f_small = load_font(12, bold=False)

    # Top title banner
    draw.text((28, 16), "Trails and Ribbons: Camera-Facing Strip Mesh & Miter Clamping", fill=fg, font=f_title)
    draw.text((28, 45), "Rendered directly from TrailRibbon.swift --dump (arc-length UVs, taper, and 170-deg hairpin guard)", fill=muted, font=f_body)

    p1 = (28, 80, 586, 532)
    p2 = (614, 80, 1172, 532)

    for box, title in [
        (p1, "A. Sword-Slash Ribbon (Wireframe + UV/Alpha Taper)"),
        (p2, "B. Sharp Hairpin Corner: Uncapped Spike vs Clamped Miter"),
    ]:
        draw.rounded_rectangle(box, radius=10, fill=panel_bg + (255,), outline=border + (255,), width=2)
        inner = (box[0] + 14, box[1] + 40, box[2] - 14, box[3] - 46)
        draw_grid(draw, inner, step=36, color=(30, 38, 54, 255))
        draw.rectangle(inner, outline=(46, 56, 76, 255), width=1)
        draw.text((box[0] + 16, box[1] + 12), title, fill=fg, font=f_sub)

    # ---- Panel 1: Sword-Slash Ribbon ----
    p1_inner = (p1[0] + 24, p1[1] + 50, p1[2] - 24, p1[3] - 58)
    slash_verts = data["slash_mesh"]["vertices"]
    slash_idx = data["slash_mesh"]["indices"]
    slash_spine = data["slash_spine"]

    all_p1 = [(v["x"], v["y"]) for v in slash_verts]
    to_px1, _ = map_bounds(all_p1, p1_inner, pad_frac=0.10)

    # Fill triangles with smooth UV/alpha gradient (deep indigo tail -> cyan mid -> white-cyan head)
    for t in range(0, len(slash_idx), 3):
        v0 = slash_verts[slash_idx[t]]
        v1 = slash_verts[slash_idx[t + 1]]
        v2 = slash_verts[slash_idx[t + 2]]
        u_avg = (v0["u"] + v1["u"] + v2["u"]) / 3.0
        a_avg = (v0["a"] + v1["a"] + v2["a"]) / 3.0
        r = int(35 + 215 * (u_avg ** 1.6))
        g = int(110 + 140 * (u_avg ** 0.85))
        b = 255
        alpha = int(35 + 210 * a_avg)
        poly = [to_px1(v0["x"], v0["y"]), to_px1(v1["x"], v1["y"]), to_px1(v2["x"], v2["y"])]
        draw.polygon(poly, fill=(r, g, b, alpha))

    # Wireframe triangle mesh overlay
    for t in range(0, len(slash_idx), 3):
        v0 = slash_verts[slash_idx[t]]
        v1 = slash_verts[slash_idx[t + 1]]
        v2 = slash_verts[slash_idx[t + 2]]
        u_avg = (v0["u"] + v1["u"] + v2["u"]) / 3.0
        pts = [to_px1(v0["x"], v0["y"]), to_px1(v1["x"], v1["y"]), to_px1(v2["x"], v2["y"])]
        wire_col = (225, 245, 255, int(65 + 140 * u_avg))
        draw.line([pts[0], pts[1], pts[2], pts[0]], fill=wire_col, width=1)

    # Spine centerline & anchor nodes
    spine_px = [to_px1(p[0], p[1]) for p in slash_spine]
    draw.line(spine_px, fill=(255, 204, 80, 220), width=2)
    for i, (px, py) in enumerate(spine_px):
        rad = 3 if i < len(spine_px) - 1 else 5
        col = (255, 220, 110, 255) if i < len(spine_px) - 1 else (255, 110, 90, 255)
        draw.ellipse((px - rad, py - rad, px + rad, py + rad), fill=col)

    # Label tail and head
    tx, ty = spine_px[0]
    hx, hy = spine_px[-1]
    draw.text((tx - 58, ty + 10), "Tail (u=0, a=0)", fill=muted, font=f_small)
    draw.text((hx - 115, hy - 26), "Head (u=1, a=1)", fill=(255, 232, 165), font=f_small)

    # UV gradient bar at bottom of Panel 1
    bar_x0, bar_y0, bar_x1, bar_y1 = p1[0] + 24, p1[3] - 34, p1[0] + 240, p1[3] - 20
    for bx in range(bar_x0, bar_x1):
        u = (bx - bar_x0) / max(1, bar_x1 - bar_x0)
        r = int(35 + 215 * (u ** 1.6))
        g = int(110 + 140 * (u ** 0.85))
        draw.line([(bx, bar_y0), (bx, bar_y1)], fill=(r, g, 255, int(55 + 200 * u)))
    draw.rectangle((bar_x0, bar_y0, bar_x1, bar_y1), outline=(120, 138, 168, 255), width=1)
    draw.text((bar_x1 + 10, bar_y0 - 1), "UV u: 0.0 -> 1.0  |  22 pts -> 44 verts, 42 tris", fill=muted, font=f_small)

    # ---- Panel 2: Hairpin Uncapped vs Clamped Miter ----
    p2_inner = (p2[0] + 24, p2[1] + 50, p2[2] - 24, p2[3] - 58)
    uncapped_v = data["hairpin_uncapped"]["vertices"]
    uncapped_i = data["hairpin_uncapped"]["indices"]
    clamped_v = data["hairpin_clamped"]["vertices"]
    clamped_i = data["hairpin_clamped"]["indices"]
    hp_spine = data["hairpin_spine"]

    all_p2 = [(v["x"], v["y"]) for v in uncapped_v] + [(v["x"], v["y"]) for v in clamped_v]
    to_px2, _ = map_bounds(all_p2, p2_inner, pad_frac=0.10)

    # Draw uncapped miter spike in translucent crimson + outline
    for t in range(0, len(uncapped_i), 3):
        v0, v1, v2 = uncapped_v[uncapped_i[t]], uncapped_v[uncapped_i[t + 1]], uncapped_v[uncapped_i[t + 2]]
        poly = [to_px2(v0["x"], v0["y"]), to_px2(v1["x"], v1["y"]), to_px2(v2["x"], v2["y"])]
        draw.polygon(poly, fill=(245, 72, 86, 68))
        draw.line([poly[0], poly[1], poly[2], poly[0]], fill=(255, 105, 115, 210), width=1)

    # Draw clamped miter ribbon in crisp emerald-cyan
    for t in range(0, len(clamped_i), 3):
        v0, v1, v2 = clamped_v[clamped_i[t]], clamped_v[clamped_i[t + 1]], clamped_v[clamped_i[t + 2]]
        poly = [to_px2(v0["x"], v0["y"]), to_px2(v1["x"], v1["y"]), to_px2(v2["x"], v2["y"])]
        draw.polygon(poly, fill=(46, 214, 178, 130))
        draw.line([poly[0], poly[1], poly[2], poly[0]], fill=(132, 255, 224, 235), width=2)

    # Hairpin spine
    hp_px = [to_px2(p[0], p[1]) for p in hp_spine]
    draw.line(hp_px, fill=(255, 215, 96, 240), width=2)
    for px, py in hp_px:
        draw.ellipse((px - 4, py - 4, px + 4, py + 4), fill=(255, 215, 96, 255))

    # Measure apex half-widths directly from dumped vertices (vertex pair at index 2 -> verts 4 & 5)
    u_left, u_right = uncapped_v[4], uncapped_v[5]
    c_left, c_right = clamped_v[4], clamped_v[5]
    u_half = 0.5 * np.hypot(u_right["x"] - u_left["x"], u_right["y"] - u_left["y"])
    c_half = 0.5 * np.hypot(c_right["x"] - c_left["x"], c_right["y"] - c_left["y"])
    base_half = 0.18
    u_ratio = u_half / base_half
    c_ratio = c_half / base_half

    # Annotate apex spike tip with clean leader lines clear of mesh geometry
    spike_tip = max([to_px2(u_left["x"], u_left["y"]), to_px2(u_right["x"], u_right["y"])], key=lambda p: p[0])
    clamp_tip = max([to_px2(c_left["x"], c_left["y"]), to_px2(c_right["x"], c_right["y"])], key=lambda p: p[0])
    draw.ellipse((spike_tip[0] - 4, spike_tip[1] - 4, spike_tip[0] + 4, spike_tip[1] + 4), fill=(255, 95, 105, 255))
    draw.ellipse((clamp_tip[0] - 4, clamp_tip[1] - 4, clamp_tip[0] + 4, clamp_tip[1] + 4), fill=(132, 255, 224, 255))
    draw.line([(spike_tip[0], spike_tip[1] - 6), (spike_tip[0] - 18, spike_tip[1] - 44)], fill=(255, 130, 140, 210), width=1)
    draw.text((spike_tip[0] - 155, spike_tip[1] - 62), f"Uncapped spike ({u_ratio:.2f}x)", fill=(255, 130, 140), font=f_small)
    draw.line([(clamp_tip[0], clamp_tip[1] + 6), (clamp_tip[0] + 10, clamp_tip[1] + 54)], fill=(132, 255, 224, 210), width=1)
    draw.text((clamp_tip[0] - 45, clamp_tip[1] + 58), f"Clamped ({c_ratio:.2f}x limit)", fill=(132, 255, 224), font=f_small)

    # Legend at bottom of Panel 2
    ly = p2[3] - 31
    lx = p2[0] + 24
    draw.rectangle((lx, ly + 2, lx + 14, ly + 14), fill=(245, 72, 86, 150), outline=(255, 105, 115, 255))
    draw.text((lx + 20, ly), "Uncapped miter", fill=muted, font=f_small)
    draw.rectangle((lx + 138, ly + 2, lx + 152, ly + 14), fill=(46, 214, 178, 175), outline=(132, 255, 224, 255))
    draw.text((lx + 158, ly), "Clamped (maxMiterLimit=1.6)", fill=muted, font=f_small)
    draw.line([(lx + 356, ly + 8), (lx + 374, ly + 8)], fill=(255, 215, 96, 255), width=2)
    draw.text((lx + 380, ly), "Trail spine", fill=muted, font=f_small)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "trails.png")
    img.convert("RGB").save(out_path, format="PNG", optimize=True)
    size_kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({size_kb:.1f} KB, {W}x{H})")


if __name__ == "__main__":
    main()
