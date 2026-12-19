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
        exe = os.path.join(td, "ssao_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(skill_dir, "SSAOLite.swift"),
            os.path.join(skill_dir, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def decode_rgb(b64_str: str, w: int, h: int) -> Image.Image:
    raw = base64.b64decode(b64_str)
    arr = np.frombuffer(raw, dtype=np.uint8).reshape((h, w, 3))
    return Image.fromarray(arr, mode="RGB")


def main():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = fetch_swift_dump(skill_dir)
    sw, sh = data["width"], data["height"]

    W, H = 1020, 790
    img = Image.new("RGB", (W, H), (14, 18, 27))
    draw = ImageDraw.Draw(img)

    f_title = load_font(21, bold=True)
    f_sub = load_font(15, bold=True)
    f_body = load_font(13, bold=False)
    f_small = load_font(11, bold=False)

    draw.text((24, 14), "SSAO Lite: Hemisphere Kernel, Range Check & Depth-Aware Bilateral Blur", fill=(234, 240, 250), font=f_title)
    draw.text((24, 42), "CPU G-buffer + 8-tap SSAO rendered directly from SSAOLite.swift --dump (floating sphere shows zero halo)", fill=(154, 168, 192), font=f_body)

    pw = 478
    ph = 338
    gap_x = 16
    gap_y = 16
    x0, y0 = 24, 76

    panels = [
        ((x0, y0, x0 + pw, y0 + ph), "depth", "1. Depth-Shaded Geometry", "Linear view depth (bright = near floating sphere, dark = back wall)"),
        ((x0 + pw + gap_x, y0, x0 + 2 * pw + gap_x, y0 + ph), "raw_ao", "2. Raw 8-Tap SSAO (4x4 Rotation)", "Low-discrepancy kernel; 4x4 tile converts banding to high-freq noise"),
        ((x0, y0 + ph + gap_y, x0 + pw, y0 + 2 * ph + gap_y), "blur_ao", "3. 5x5 Depth-Aware Bilateral Blur", "Smooths 4x4 noise cleanly while preserving sharp silhouette edges"),
        ((x0 + pw + gap_x, y0 + ph + gap_y, x0 + 2 * pw + gap_x, y0 + 2 * ph + gap_y), "composite", "4. Final Lit + AO Composite", "Crisp contact darkening in corners, zero halo behind floating sphere"),
    ]

    for box, key, title, sub in panels:
        bx0, by0, bx1, by1 = box
        draw.rounded_rectangle(box, radius=9, fill=(21, 27, 39), outline=(52, 63, 84), width=2)
        draw.text((bx0 + 14, by0 + 10), title, fill=(234, 240, 250), font=f_sub)
        draw.text((bx0 + 14, by0 + 30), sub, fill=(148, 164, 188), font=f_small)

        panel_img = decode_rgb(data[key], sw, sh)
        # Keep exact aspect ratio (260x170 -> 544x355? fit inside 544x274 cleanly)
        avail_w = (bx1 - bx0) - 24
        avail_h = (by1 - by0) - 60
        scale = min(avail_w / sw, avail_h / sh)
        tw = int(round(sw * scale))
        th = int(round(sh * scale))
        ox = bx0 + 12 + (avail_w - tw) // 2
        oy = by0 + 48 + (avail_h - th) // 2

        # Use nearest for raw_ao so 4x4 noise texture stays crisp and visible, bilinear for others
        resample = Image.Resampling.NEAREST if key == "raw_ao" else Image.Resampling.BILINEAR
        resized = panel_img.resize((tw, th), resample=resample)
        img.paste(resized, (ox, oy))
        draw.rectangle((ox, oy, ox + tw, oy + th), outline=(64, 78, 104), width=1)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "ssao.png")
    img.save(out_path, format="PNG", optimize=True)
    size_kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({size_kb:.1f} KB, {W}x{H})")


if __name__ == "__main__":
    main()
