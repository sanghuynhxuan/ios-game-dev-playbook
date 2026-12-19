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
        exe = os.path.join(td, "particles_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(skill_dir, "ParticleSystem.swift"),
            os.path.join(skill_dir, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def draw_emitter_snapshot(img, box, title, subtitle, particles, world_bounds, draw_streaks=False, font_sub=None, font_small=None):
    draw = ImageDraw.Draw(img, "RGBA")
    x0, y0, x1, y1 = box
    draw.rounded_rectangle(box, radius=8, fill=(21, 27, 39, 255), outline=(52, 63, 84, 255), width=2)
    draw.text((x0 + 12, y0 + 10), title, fill=(232, 238, 248, 255), font=font_sub)
    draw.text((x0 + 12, y0 + 29), subtitle, fill=(144, 158, 182, 255), font=font_small)

    ix0, iy0, ix1, iy1 = x0 + 10, y0 + 50, x1 - 10, y1 - 14
    draw.rectangle((ix0, iy0, ix1, iy1), fill=(11, 14, 22, 255), outline=(42, 52, 70, 255), width=1)

    # Subtle crosshair grid
    cx_px = 0.5 * (ix0 + ix1)
    cy_px = 0.5 * (iy0 + iy1)
    draw.line([(cx_px, iy0), (cx_px, iy1)], fill=(25, 32, 46, 255), width=1)
    draw.line([(ix0, cy_px), (ix1, cy_px)], fill=(25, 32, 46, 255), width=1)

    xmin, xmax, ymin, ymax = world_bounds
    iw = ix1 - ix0
    ih = iy1 - iy0
    wcx = 0.5 * (xmin + xmax)
    wcy = 0.5 * (ymin + ymax)
    scale = min(iw / (xmax - xmin), ih / (ymax - ymin))

    def to_px(x, y):
        px = cx_px + (x - wcx) * scale
        py = cy_px - (y - wcy) * scale
        return px, py

    # Additive-like layered glow using soft concentric circles
    for p in particles:
        px, py = to_px(p["x"], p["y"])
        if px < ix0 + 3 or px > ix1 - 3 or py < iy0 + 3 or py > iy1 - 3:
            continue
        r = int(np.clip(p["r"] * 255, 0, 255))
        g = int(np.clip(p["g"] * 255, 0, 255))
        b = int(np.clip(p["b"] * 255, 0, 255))
        a = float(np.clip(p["a"], 0.0, 1.0))
        rad = max(2.0, float(p["s"]) * (7.5 if not draw_streaks else 4.2))

        if draw_streaks:
            vx, vy = p["vx"], p["vy"]
            tx, ty = to_px(p["x"] - vx * 0.045, p["y"] - vy * 0.045)
            tx = np.clip(tx, ix0 + 2, ix1 - 2)
            ty = np.clip(ty, iy0 + 2, iy1 - 2)
            draw.line([(tx, ty), (px, py)], fill=(r, g, b, int(190 * a)), width=2 if p["c"] == 0 else 1)

        # Outer halo
        hr = rad * 1.9
        draw.ellipse((px - hr, py - hr, px + hr, py + hr), fill=(r, g, b, int(48 * a)))
        # Core
        draw.ellipse((px - rad, py - rad, px + rad, py + rad), fill=(r, g, b, int(215 * a)))
        # Hot center
        cr = max(1.0, rad * 0.45)
        draw.ellipse((px - cr, py - cr, px + cr, py + cr), fill=(min(255, r + 55), min(255, g + 55), min(255, b + 55), int(230 * a)))


def draw_curves_panel(img, box, curves, font_sub, font_body, font_small):
    draw = ImageDraw.Draw(img, "RGBA")
    x0, y0, x1, y1 = box
    draw.rounded_rectangle(box, radius=8, fill=(21, 27, 39, 255), outline=(52, 63, 84, 255), width=2)
    draw.text((x0 + 16, y0 + 12), "B. Lifetime Curves & Quadratic Drag", fill=(232, 238, 248, 255), font=font_sub)
    draw.text((x0 + 16, y0 + 32), "Piecewise-linear keyframes + stable drag v/(1 + k*v*dt)", fill=(144, 158, 182, 255), font=font_small)

    px0, py0, px1, py1 = x0 + 54, y0 + 62, x1 - 24, y1 - 108
    draw.rectangle((px0, py0, px1, py1), fill=(13, 17, 26, 255), outline=(56, 68, 90, 255), width=1)

    pw = px1 - px0
    ph = py1 - py0

    # Gridlines & axis ticks
    for k in range(5):
        frac = k / 4.0
        gy = py1 - frac * ph
        gx = px0 + frac * pw
        draw.line([(px0, gy), (px1, gy)], fill=(28, 36, 52, 255), width=1)
        draw.line([(gx, py0), (gx, py1)], fill=(28, 36, 52, 255), width=1)
        draw.text((px0 - 34, gy - 7), f"{frac:.2f}", fill=(144, 158, 182, 255), font=font_small)
        draw.text((gx - 12, py1 + 6), f"{frac:.2f}", fill=(144, 158, 182, 255), font=font_small)

    draw.text((px0 + pw * 0.5 - 78, py1 + 26), "Normalized Lifetime (age / life)", fill=(184, 198, 222, 255), font=font_small)

    ts = curves["t"]
    series = [
        ("Size curve (keyframes)", curves["size"], (255, 196, 64, 255), 3),
        ("Alpha curve (RGBA.a)", curves["alpha"], (82, 214, 255, 255), 3),
        ("Speed (drag k = 0.0)", curves["speed_drag0"], (138, 150, 172, 210), 2),
        ("Speed (drag k = 2.0)", curves["speed_drag2"], (96, 228, 152, 255), 2),
        ("Speed (drag k = 6.0)", curves["speed_drag6"], (255, 108, 128, 255), 2),
    ]

    for _, vals, col, width in series:
        pts = [(px0 + t * pw, py1 - v * ph) for t, v in zip(ts, vals)]
        draw.line(pts, fill=col, width=width)

    # Highlight keyframe knots on Size curve
    for kt, kv in [(0.0, 0.45), (0.35, 1.0), (1.0, 0.15)]:
        kx = px0 + kt * pw
        ky = py1 - kv * ph
        draw.ellipse((kx - 4, ky - 4, kx + 4, ky + 4), fill=(255, 228, 130, 255), outline=(21, 27, 39, 255))

    # Legend (2 columns below axis label)
    leg_y = py1 + 52
    for idx, (label, _, col, _) in enumerate(series):
        col_i = idx % 2
        row_i = idx // 2
        lx = x0 + 24 + col_i * 218
        ly = leg_y + row_i * 18
        draw.line([(lx, ly + 6), (lx + 18, ly + 6)], fill=col, width=3)
        draw.text((lx + 24, ly - 1), label, fill=(210, 220, 236, 255), font=font_small)


def main():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = fetch_swift_dump(skill_dir)

    W, H = 1240, 560
    img = Image.new("RGBA", (W, H), (15, 19, 28, 255))
    draw = ImageDraw.Draw(img, "RGBA")

    f_title = load_font(22, bold=True)
    f_sub = load_font(14, bold=True)
    f_body = load_font(13, bold=False)
    f_small = load_font(11, bold=False)

    draw.text((24, 14), "CPU Particle System: Fixed-Capacity Swap-Remove Pool", fill=(232, 238, 248, 255), font=f_title)
    draw.text((24, 42), "Rendered directly from ParticleSystem.swift --dump (zero heap churn, seeded SplitMix64, death sub-emitters)", fill=(154, 168, 192, 255), font=f_body)

    # Left: 3 side-by-side emitter snapshots
    draw.text((24, 72), "A. Three Emitter Shapes (Seeded Deterministic Snapshots)", fill=(216, 226, 242, 255), font=f_sub)
    snap_top, snap_bot = 96, 536
    sw = 224
    gap = 12
    x_start = 24

    draw_emitter_snapshot(
        img,
        (x_start, snap_top, x_start + sw, snap_bot),
        "Cone Flame",
        f"{len(data['flame'])} live | lift + curl wind",
        data["flame"],
        (-1.8, 1.8, -1.6, 2.5),
        draw_streaks=False,
        font_sub=f_sub,
        font_small=f_small,
    )
    draw_emitter_snapshot(
        img,
        (x_start + sw + gap, snap_top, x_start + 2 * sw + gap, snap_bot),
        "Ring Shockwave",
        f"{len(data['ring'])} live | radial + drag",
        data["ring"],
        (-1.8, 1.8, -1.8, 1.8),
        draw_streaks=False,
        font_sub=f_sub,
        font_small=f_small,
    )
    draw_emitter_snapshot(
        img,
        (x_start + 2 * (sw + gap), snap_top, x_start + 3 * sw + 2 * gap, snap_bot),
        "Burst Sparks",
        f"{len(data['sparks'])} live | gravity + sub-burst",
        data["sparks"],
        (-2.2, 2.2, -2.2, 2.2),
        draw_streaks=True,
        font_sub=f_sub,
        font_small=f_small,
    )

    # Right: Lifetime curves
    curves_box = (x_start + 3 * sw + 2 * gap + 18, 72, W - 24, snap_bot)
    draw_curves_panel(img, curves_box, data["curves"], f_sub, f_body, f_small)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "particles.png")
    img.convert("RGB").save(out_path, format="PNG", optimize=True)
    size_kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({size_kb:.1f} KB, {W}x{H})")


if __name__ == "__main__":
    main()
