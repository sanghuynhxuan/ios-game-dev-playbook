#!/usr/bin/env python3
"""Render media/bullet-patterns.png from BulletPatterns.swift --dump output."""
import json
import math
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
        exe = os.path.join(td, "bullets_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(HERE, "BulletPatterns.swift"),
            os.path.join(HERE, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def draw_dashed_circle(draw, cx, cy, r, color, segments=48, width=1):
    for i in range(0, segments, 2):
        a0 = 2.0 * math.pi * i / segments
        a1 = 2.0 * math.pi * (i + 1) / segments
        p0 = (cx + r * math.cos(a0), cy + r * math.sin(a0))
        p1 = (cx + r * math.cos(a1), cy + r * math.sin(a1))
        draw.line([p0, p1], fill=color, width=width)


def main():
    panels = run_swift_dump()

    pw = 410
    ph = 385
    pad = 26
    gap = 22
    header_h = 74
    footer_h = 34

    img_w = pad * 2 + pw * 2 + gap
    img_h = header_h + ph * 2 + gap + footer_h

    img = Image.new("RGB", (img_w, img_h), (11, 15, 28))
    draw = ImageDraw.Draw(img)

    f_title = load_font(22, bold=True)
    f_sub = load_font(13, bold=False)
    f_head = load_font(14, bold=True)
    f_small = load_font(11, bold=False)
    f_tiny = load_font(10, bold=False)

    draw.text((pad, 16), "Bullet-Hell Projectile Patterns & Dodge-Corridor Safety", fill=(241, 245, 249), font=f_title)
    draw.text(
        (pad, 45),
        "Fixed-capacity swap-remove pool (zero allocations) | Dashed circle = player dodge ring | Green ring = 2x hitbox clearance",
        fill=(148, 163, 184),
        font=f_sub,
    )

    palettes = [
        ((56, 189, 248), (186, 230, 253)),   # Cyan
        ((192, 132, 252), (243, 232, 255)),  # Purple
        ((251, 146, 60), (255, 237, 213)),   # Orange
        ((244, 114, 182), (252, 231, 243)),  # Pink
    ]

    arena_half = 215.0

    for idx, panel in enumerate(panels[:4]):
        col = idx % 2
        row = idx // 2
        x0 = pad + col * (pw + gap)
        y0 = header_h + row * (ph + gap)
        x1 = x0 + pw
        y1 = y0 + ph

        # Panel frame
        draw.rectangle([x0, y0, x1, y1], fill=(17, 24, 39), outline=(51, 65, 85), width=1)
        draw.text((x0 + 14, y0 + 10), panel["title"], fill=(248, 250, 252), font=f_head)
        draw.text((x0 + 14, y0 + 30), panel["subtitle"], fill=(148, 163, 184), font=f_small)

        # Arena viewport inside panel
        vx0 = x0 + 16
        vy0 = y0 + 52
        vx1 = x1 - 16
        vy1 = y1 - 14
        vw = vx1 - vx0
        vh = vy1 - vy0
        cx = (vx0 + vx1) / 2.0
        cy = (vy0 + vy1) / 2.0
        scale = min(vw, vh) / (2.0 * arena_half)

        draw.rectangle([vx0, vy0, vx1, vy1], fill=(9, 13, 24), outline=(30, 41, 59), width=1)

        # Subtle crosshairs
        draw.line([(vx0, cy), (vx1, cy)], fill=(22, 31, 48), width=1)
        draw.line([(cx, vy0), (cx, vy1)], fill=(22, 31, 48), width=1)

        # Player dodge ring
        rr = panel["ringRadius"] * scale
        draw_dashed_circle(draw, cx, cy, rr, (51, 65, 85), segments=56, width=1)

        def to_px(wx, wy):
            return (cx + wx * scale, cy + wy * scale)

        # Emitter boss core at (0, 0)
        draw.ellipse([cx - 8, cy - 8, cx + 8, cy + 8], fill=(239, 68, 68), outline=(254, 202, 202), width=2)

        # Bullets + short velocity tail (track screen coords for label clearance)
        outer_col, core_col = palettes[idx % len(palettes)]
        bullet_pts = []
        for b in panel["bullets"]:
            bx, by = to_px(b["x"], b["y"])
            if bx < vx0 + 2 or bx > vx1 - 2 or by < vy0 + 2 or by > vy1 - 2:
                continue
            spd = max(1.0, (b["vx"] ** 2 + b["vy"] ** 2) ** 0.5)
            tx = bx - (b["vx"] / spd) * 11.0
            ty = by - (b["vy"] / spd) * 11.0
            bullet_pts.append((bx, by))
            bullet_pts.append((tx, ty))
            draw.line([(tx, ty), (bx, by)], fill=outer_col, width=2)
            br = max(2.6, b["r"] * scale)
            draw.ellipse([bx - br, by - br, bx + br, by + br], fill=outer_col)
            cr = max(1.3, br * 0.55)
            draw.ellipse([bx - cr, by - cr, bx + cr, by + cr], fill=core_col)

        # Player position + hitbox + 2x safety clearance circle
        px, py = to_px(panel["playerX"], panel["playerY"])
        pr = max(3.5, panel["playerR"] * scale)
        safe_r = pr * 2.0
        draw_dashed_circle(draw, px, py, safe_r, (74, 222, 128), segments=20, width=1)
        draw.ellipse([px - pr, py - pr, px + pr, py + pr], fill=(34, 197, 94), outline=(220, 252, 231), width=1)

        # Place "Player" pill at the candidate offset maximizing clearance from all bullets/trails
        lbl = "Player"
        lb = draw.textbbox((0, 0), lbl, font=f_tiny)
        lw, lh = lb[2] - lb[0] + 10, lb[3] - lb[1] + 8
        candidates = [
            (px - lw / 2.0, py + safe_r + 5),             # below
            (px - safe_r - lw - 6, py - lh / 2.0),        # left
            (px + safe_r + 6, py - lh / 2.0),             # right
            (px - lw / 2.0, py - safe_r - lh - 5),        # above
            (px - safe_r - lw - 4, py + safe_r + 2),      # bottom-left
            (px + safe_r + 4, py + safe_r + 2),           # bottom-right
        ]
        best_box = candidates[0]
        best_clear = -1.0
        for (lx, ly) in candidates:
            if lx < vx0 + 4 or lx + lw > vx1 - 4 or ly < vy0 + 4 or ly + lh > vy1 - 4:
                continue
            min_d = 1e9
            for (bx, by) in bullet_pts:
                dx_r = max(lx - bx, 0.0, bx - (lx + lw))
                dy_r = max(ly - by, 0.0, by - (ly + lh))
                d_r = (dx_r * dx_r + dy_r * dy_r) ** 0.5
                if d_r < min_d:
                    min_d = d_r
            if min_d > best_clear:
                best_clear = min_d
                best_box = (lx, ly)
        lx, ly = best_box
        draw.rectangle([lx, ly, lx + lw, ly + lh], fill=(9, 13, 24), outline=(34, 197, 94), width=1)
        draw.text((lx + 5 - lb[0], ly + 4 - lb[1]), lbl, fill=(134, 239, 172), font=f_tiny)

        # Status badge bottom-right of viewport
        badge_txt = "FAIR" if panel["isFair"] else "TIGHT"
        bcol = (22, 101, 52) if panel["isFair"] else (127, 29, 29)
        tcol = (187, 247, 208) if panel["isFair"] else (254, 202, 202)
        draw.rectangle([vx1 - 52, vy0 + 6, vx1 - 6, vy0 + 22], fill=bcol)
        draw.text((vx1 - 44, vy0 + 8), badge_txt, fill=tcol, font=f_tiny)

    draw.text(
        (pad, img_h - 24),
        "Generated from BulletPatterns.swift --dump (60 Hz fixed timestep, simd SIMD2<Float>)",
        fill=(100, 116, 139),
        font=f_tiny,
    )

    out_dir = os.path.join(HERE, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "bullet-patterns.png")
    img.save(out_path, optimize=True)
    sz = os.path.getsize(out_path)
    print(f"wrote {out_path} ({sz // 1024} KB, {img_w}x{img_h})")


if __name__ == "__main__":
    main()
