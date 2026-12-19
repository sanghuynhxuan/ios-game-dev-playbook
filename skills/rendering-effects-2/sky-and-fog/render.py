#!/usr/bin/env python3
import sys
sys.dont_write_bytecode = True

import base64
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
        exe = os.path.join(td, "skyfog_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(skill_dir, "SkyAndFog.swift"),
            os.path.join(skill_dir, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def decode_scene(b64_str: str, w: int, h: int) -> Image.Image:
    raw = base64.b64decode(b64_str)
    arr = np.frombuffer(raw, dtype=np.uint8).reshape((h, w, 3))
    return Image.fromarray(arr, mode="RGB")


def main():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = fetch_swift_dump(skill_dir)
    sw, sh = data["width"], data["height"]

    W, H = 1200, 720
    img = Image.new("RGB", (W, H), (14, 18, 27))
    draw = ImageDraw.Draw(img)

    f_title = load_font(22, bold=True)
    f_sub = load_font(15, bold=True)
    f_body = load_font(13, bold=False)
    f_small = load_font(11, bold=False)

    draw.text((24, 14), "Analytic Sky Dome and Aerial-Perspective Height Fog", fill=(234, 240, 250), font=f_title)
    draw.text((24, 42), "Rendered directly from SkyAndFog.swift --dump (Henyey-Greenstein Mie halo + analytical height fog)", fill=(154, 168, 192), font=f_body)

    # 2x2 panel layout
    pw = 568
    ph = 304
    gap_x = 16
    gap_y = 16
    x0, y0 = 24, 76
    boxes = [
        (x0, y0, x0 + pw, y0 + ph),
        (x0 + pw + gap_x, y0, x0 + 2 * pw + gap_x, y0 + ph),
        (x0, y0 + ph + gap_y, x0 + pw, y0 + 2 * ph + gap_y),
        (x0 + pw + gap_x, y0 + ph + gap_y, x0 + 2 * pw + gap_x, y0 + 2 * ph + gap_y),
    ]

    scene_specs = [
        (boxes[0], "noon", "A. Noon (Sun El = 54 deg)", "Azure zenith, pale horizon, valley mist"),
        (boxes[1], "sunset", "B. Golden Sunset (Sun El = 8.5 deg)", "Crisp sun disc + Mie halo + warm aerial fog"),
        (boxes[2], "night", "C. Twilight / Night (Sun El = -14 deg)", "Deep indigo zenith + cool ridge mist"),
    ]

    for box, key, title, sub in scene_specs:
        bx0, by0, bx1, by1 = box
        draw.rounded_rectangle(box, radius=9, fill=(21, 27, 39), outline=(52, 63, 84), width=2)
        draw.text((bx0 + 14, by0 + 10), title, fill=(234, 240, 250), font=f_sub)
        draw.text((bx0 + 14, by0 + 30), sub, fill=(148, 164, 188), font=f_small)

        sc = decode_scene(data["scenes"][key], sw, sh)
        target_w = (bx1 - bx0) - 24
        target_h = (by1 - by0) - 60
        sc_resized = sc.resize((target_w, target_h), resample=Image.Resampling.BILINEAR)
        img.paste(sc_resized, (bx0 + 12, by0 + 48))
        draw.rectangle((bx0 + 12, by0 + 48, bx0 + 12 + target_w, by0 + 48 + target_h), outline=(64, 78, 104), width=1)

    # Panel D: Fog Factor vs Distance curves
    bx0, by0, bx1, by1 = boxes[3]
    draw.rounded_rectangle(boxes[3], radius=9, fill=(21, 27, 39), outline=(52, 63, 84), width=2)
    draw.text((bx0 + 14, by0 + 10), "D. Fog Factor vs Distance (Four Modes)", fill=(234, 240, 250), font=f_sub)
    draw.text((bx0 + 14, by0 + 30), "Height fog pools in valleys (y=2 m) while mountain peaks (y=35 m) stay clear", fill=(148, 164, 188), font=f_small)

    px0, py0, px1, py1 = bx0 + 54, by0 + 54, bx1 - 22, by1 - 82
    draw.rectangle((px0, py0, px1, py1), fill=(13, 17, 26), outline=(56, 68, 90), width=1)
    gw = px1 - px0
    gh = py1 - py0

    for k in range(5):
        frac = k / 4.0
        gy = py1 - frac * gh
        gx = px0 + frac * gw
        draw.line([(px0, gy), (px1, gy)], fill=(28, 36, 52), width=1)
        draw.line([(gx, py0), (gx, py1)], fill=(28, 36, 52), width=1)
        draw.text((px0 - 34, gy - 6), f"{frac:.2f}", fill=(148, 164, 188), font=f_small)
        draw.text((gx - 12, py1 + 5), f"{int(frac * 240)}m", fill=(148, 164, 188), font=f_small)

    draw.text((px0 + gw * 0.5 - 38, py1 + 22), "Distance (m)", fill=(186, 200, 224), font=f_small)

    curves = data["curves"]
    dists = curves["dist"]
    max_d = max(dists) if dists else 240.0

    series = [
        ("Linear (30..220 m)", curves["linear"], (166, 178, 202), 2),
        ("Exp (d=0.012)", curves["exp"], (82, 205, 255), 2),
        ("Exp2 (d=0.010)", curves["exp2"], (196, 128, 255), 2),
        ("Height Valley (y=2 m)", curves["height_valley"], (255, 166, 72), 3),
        ("Height Peak (y=35 m)", curves["height_peak"], (92, 232, 166), 3),
    ]

    for _, vals, col, width in series:
        pts = [(px0 + (d / max_d) * gw, py1 - v * gh) for d, v in zip(dists, vals)]
        draw.line(pts, fill=col, width=width)

    # Compact 3-col / 2-row legend below plot
    leg_y = py1 + 42
    col_xs = [bx0 + 18, bx0 + 194, bx0 + 372]
    for idx, (label, _, col, _) in enumerate(series):
        cx = col_xs[idx % 3]
        cy = leg_y + (idx // 3) * 18
        draw.line([(cx, cy + 6), (cx + 16, cy + 6)], fill=col, width=3)
        draw.text((cx + 22, cy - 1), label, fill=(210, 220, 236), font=f_small)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "sky-fog.png")
    img.save(out_path, format="PNG", optimize=True)
    size_kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({size_kb:.1f} KB, {W}x{H})")


if __name__ == "__main__":
    main()
