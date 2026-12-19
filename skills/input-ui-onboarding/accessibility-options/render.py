#!/usr/bin/env python3
import sys
sys.dont_write_bytecode = True

import json
import os
import subprocess
import tempfile
import numpy as np
from PIL import Image, ImageDraw, ImageFont


def load_font(size, bold=False):
    candidates = (
        [
            "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
            "/System/Library/Fonts/Helvetica.ttc",
            "/Library/Fonts/Arial Bold.ttf",
        ]
        if bold
        else [
            "/System/Library/Fonts/Supplemental/Arial.ttf",
            "/System/Library/Fonts/Helvetica.ttc",
            "/Library/Fonts/Arial.ttf",
        ]
    )
    for path in candidates:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size)
            except OSError:
                continue
    return ImageFont.load_default()


def hex_to_rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i : i + 2], 16) for i in (0, 2, 4))


def relative_luminance_rgb(rgb):
    arr = np.array(rgb, dtype=np.float64) / 255.0
    lin = np.where(arr <= 0.04045, arr / 12.92, np.power((arr + 0.055) / 1.055, 2.4))
    return float(0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2])


def text_color_for_bg(rgb):
    lum = relative_luminance_rgb(rgb)
    return (16, 20, 28) if lum > 0.28 else (246, 248, 252)


def draw_shape(draw, marker, cx, cy, r, fill, outline):
    if marker == "triangle":
        pts = [(cx, cy - r), (cx - r, cy + r - 1), (cx + r, cy + r - 1)]
        draw.polygon(pts, fill=fill, outline=outline)
    elif marker == "circle":
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=fill, outline=outline, width=2)
    elif marker == "diamond":
        pts = [(cx, cy - r), (cx + r, cy), (cx, cy + r), (cx - r, cy)]
        draw.polygon(pts, fill=fill, outline=outline)
    elif marker == "square":
        draw.rectangle((cx - r + 1, cy - r + 1, cx + r - 1, cy + r - 1), fill=fill, outline=outline, width=2)


def fetch_dump(skill_dir):
    with tempfile.TemporaryDirectory() as td:
        exe = os.path.join(td, "a11y_dump")
        cmd = [
            "swiftc",
            "-O",
            "-swift-version",
            "5",
            os.path.join(skill_dir, "Accessibility.swift"),
            os.path.join(skill_dir, "main.swift"),
            "-o",
            exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def render(data, out_path):
    w, h = 1200, 780
    bg = hex_to_rgb(data["backgroundHex"])
    panel_bg = (26, 32, 46)
    panel_border = (52, 62, 84)
    text_main = (238, 242, 248)
    text_muted = (158, 170, 192)
    pass_bg = (22, 82, 58)
    pass_fg = (150, 242, 198)
    fail_bg = (118, 34, 34)
    fail_fg = (255, 186, 180)
    warn_fg = (255, 168, 118)

    img = Image.new("RGB", (w, h), bg)
    draw = ImageDraw.Draw(img)

    f_title = load_font(26, bold=True)
    f_sub = load_font(15, bold=False)
    f_col = load_font(16, bold=True)
    f_mode = load_font(17, bold=True)
    f_mode_sub = load_font(13, bold=False)
    f_badge = load_font(13, bold=True)
    f_swatch = load_font(14, bold=True)
    f_meta = load_font(12, bold=False)
    f_foot = load_font(13, bold=False)

    # Header
    draw.text((28, 20), "Color-Vision Deficiency Simulation: Bad vs. Safe HUD Palette", fill=text_main, font=f_title)
    draw.text(
        (28, 54),
        "Linear-RGB 3x3 dichromacy matrices (Machado 2009) | Contrast vs #12161F HUD | Redundant shape markers",
        fill=text_muted,
        font=f_sub,
    )
    draw.line((28, 84, w - 28, 84), fill=panel_border, width=1)

    # Column headers
    draw.text((28, 98), "VISION MODE", fill=text_muted, font=f_col)
    draw.text((206, 98), "BAD PALETTE (Red/Green/Olive/Brown - Color Only)", fill=(245, 152, 140), font=f_col)
    draw.text((710, 98), "SAFE PALETTE (Okabe-Ito + Shape Markers)", fill=(120, 214, 245), font=f_col)

    mode_meta = {
        "normal": ("NORMAL", "Trichromatic vision"),
        "protanopia": ("PROTANOPIA", "L-cone loss (red-blind)"),
        "deuteranopia": ("DEUTERANOPIA", "M-cone loss (green-blind)"),
        "tritanopia": ("TRITANOPIA", "S-cone loss (blue-yellow)"),
    }

    row_top = 132
    row_h = 144
    row_gap = 12

    for idx, row in enumerate(data["rows"]):
        y0 = row_top + idx * (row_h + row_gap)
        y1 = y0 + row_h

        # Left rail card
        draw.rounded_rectangle((24, y0, 188, y1), radius=10, fill=panel_bg, outline=panel_border, width=1)
        m_title, m_sub = mode_meta[row["mode"]]
        draw.text((38, y0 + 22), m_title, fill=text_main, font=f_mode)
        draw.text((38, y0 + 48), m_sub, fill=text_muted, font=f_mode_sub)

        bad_ok = row["badMinDeltaE"] >= 20.0
        safe_ok = row["safeMinDeltaE"] >= 20.0
        draw.text(
            (38, y0 + 82),
            f"Bad min dE:  {row['badMinDeltaE']:.1f}",
            fill=pass_fg if bad_ok else fail_fg,
            font=f_badge,
        )
        draw.text(
            (38, y0 + 104),
            f"Safe min dE: {row['safeMinDeltaE']:.1f}",
            fill=pass_fg if safe_ok else fail_fg,
            font=f_badge,
        )

        # Helper to render one palette box (bad or safe)
        def draw_palette_panel(x0, x1, swatches, min_de, with_shapes):
            draw.rounded_rectangle((x0, y0, x1, y1), radius=10, fill=panel_bg, outline=panel_border, width=1)
            ok = min_de >= 20.0
            badge_text = f"min Delta-E = {min_de:.1f}  ({'PASS >= 20' if ok else 'FAIL < 20'})"
            b_bg = pass_bg if ok else fail_bg
            b_fg = pass_fg if ok else fail_fg
            draw.rounded_rectangle((x0 + 12, y0 + 10, x0 + 258, y0 + 34), radius=6, fill=b_bg)
            draw.text((x0 + 22, y0 + 14), badge_text, fill=b_fg, font=f_badge)

            pad = 12
            gap = 10
            count = len(swatches)
            sw_w = (x1 - x0 - 2 * pad - (count - 1) * gap) // count
            sw_y0 = y0 + 44
            sw_y1 = y0 + 98

            for s_idx, sw in enumerate(swatches):
                sx0 = x0 + pad + s_idx * (sw_w + gap)
                sx1 = sx0 + sw_w
                rgb = hex_to_rgb(sw["simulatedHex"])
                fg = text_color_for_bg(rgb)
                outline = (16, 20, 28) if fg[0] < 128 else (246, 248, 252)

                draw.rounded_rectangle((sx0, sw_y0, sx1, sw_y1), radius=8, fill=rgb, outline=(85, 96, 118), width=1)
                if with_shapes:
                    draw_shape(draw, sw["marker"], sx0 + 20, (sw_y0 + sw_y1) // 2, 8, fill=fg, outline=outline)
                    draw.text((sx0 + 36, sw_y0 + 18), sw["label"], fill=fg, font=f_swatch)
                else:
                    bbox = draw.textbbox((0, 0), sw["label"], font=f_swatch)
                    tw = bbox[2] - bbox[0]
                    draw.text((sx0 + (sw_w - tw) // 2, sw_y0 + 18), sw["label"], fill=fg, font=f_swatch)

                cr = sw["contrastOnDark"]
                if cr < 3.0:
                    cr_label = f"HUD {cr:.2f}:1 LOW"
                    cr_color = warn_fg
                else:
                    cr_label = f"vs HUD {cr:.1f}:1"
                    cr_color = text_muted
                draw.text((sx0 + 4, sw_y1 + 6), sw["simulatedHex"], fill=text_main, font=f_meta)
                draw.text((sx0 + 4, sw_y1 + 22), cr_label, fill=cr_color, font=f_meta)

        draw_palette_panel(200, 684, row["badSwatches"], row["badMinDeltaE"], with_shapes=False)
        draw_palette_panel(700, 1176, row["safeSwatches"], row["safeMinDeltaE"], with_shapes=True)

    # Footer
    draw.text(
        (28, h - 26),
        "Targets: WCAG 2.1 AA UI/Large >= 3.0:1, Normal Text >= 4.5:1 | Pairwise perceptual separation CIE76 Delta-E >= 20.0",
        fill=text_muted,
        font=f_foot,
    )

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    img.save(out_path, format="PNG", optimize=True)


def main():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    if len(sys.argv) >= 2 and os.path.isfile(sys.argv[1]):
        with open(sys.argv[1], "r", encoding="utf-8") as f:
            data = json.load(f)
    else:
        data = fetch_dump(skill_dir)
    out_path = sys.argv[2] if len(sys.argv) >= 3 else os.path.join(skill_dir, "media", "colorblind-palettes.png")
    render(data, out_path)
    sz_kb = os.path.getsize(out_path) / 1024.0
    print(f"wrote {out_path} ({sz_kb:.1f} KB)")


if __name__ == "__main__":
    main()
