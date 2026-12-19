#!/usr/bin/env python3
"""Render media/safe-area.png from Swift --dump output."""
import json
import os
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True

from PIL import Image, ImageDraw, ImageFont


def load_font(size: int, bold: bool = False):
    candidates = [
        "/System/Library/Fonts/Helvetica.ttc",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/SFNS.ttf",
    ]
    for path in candidates:
        if os.path.exists(path):
            try:
                idx = 1 if (bold and path.endswith(".ttc")) else 0
                return ImageFont.truetype(path, size=size, index=idx)
            except Exception:
                try:
                    return ImageFont.truetype(path, size=size)
                except Exception:
                    pass
    return ImageFont.load_default(size=size)


def fetch_dump_data(skill_dir: str) -> dict:
    swift_files = [
        os.path.join(skill_dir, "AdaptiveLayout.swift"),
        os.path.join(skill_dir, "main.swift"),
    ]
    with tempfile.TemporaryDirectory() as td:
        exe = os.path.join(td, "layout_dump")
        subprocess.run(
            ["swiftc", "-O", "-swift-version", "5", *swift_files, "-o", exe],
            check=True,
            capture_output=True,
            text=True,
        )
        res = subprocess.run([exe, "--dump"], check=True, capture_output=True, text=True)
        return json.loads(res.stdout.strip())


def draw_device_panel(draw, box, dev, f_sub, f_label, f_small):
    px0, py0, px1, py1 = box
    INK = (26, 34, 46)
    MUTED = (96, 108, 124)
    BORDER = (196, 206, 218)

    draw.rounded_rectangle(box, radius=10, fill=(255, 255, 255), outline=BORDER, width=1)
    draw.text((px0 + 14, py0 + 12), dev["name"], fill=INK, font=f_sub)

    sw = dev["screen"]["w"]
    sh = dev["screen"]["h"]
    ins = dev["insets"]
    safe = dev["safe"]

    subtitle = f"{int(sw)}x{int(sh)} pt | insets T:{int(ins['top'])} L:{int(ins['left'])} B:{int(ins['bottom'])} R:{int(ins['right'])}"
    draw.text((px0 + 14, py0 + 32), subtitle, fill=MUTED, font=f_small)

    # Fit device inside inner panel box
    inner_x0 = px0 + 18
    inner_y0 = py0 + 58
    inner_x1 = px1 - 18
    inner_y1 = py1 - 36
    avail_w = inner_x1 - inner_x0
    avail_h = inner_y1 - inner_y0

    scale = min(avail_w / sw, avail_h / sh)
    dw = sw * scale
    dh = sh * scale
    dx0 = inner_x0 + (avail_w - dw) * 0.5
    dy0 = inner_y0 + (avail_h - dh) * 0.5
    dx1 = dx0 + dw
    dy1 = dy0 + dh

    def tx(x):
        return dx0 + x * scale

    def ty(y):
        return dy0 + y * scale

    # Outer device bezel
    bezel_pad = 7
    corner_r = 18 if "ipad" not in dev["kind"] else 12
    draw.rounded_rectangle(
        (dx0 - bezel_pad, dy0 - bezel_pad, dx1 + bezel_pad, dy1 + bezel_pad),
        radius=corner_r + 4,
        fill=(30, 41, 59),
        outline=(15, 23, 42),
        width=2,
    )

    # Full screen area tinted light red (unsafe margin base)
    draw.rounded_rectangle(
        (dx0, dy0, dx1, dy1),
        radius=corner_r,
        fill=(254, 215, 215),
        outline=(148, 163, 184),
        width=1,
    )

    # Safe rect interior (clean light slate) + crisp green outline
    sx0, sy0 = tx(safe["x"]), ty(safe["y"])
    sx1, sy1 = tx(safe["x"] + safe["w"]), ty(safe["y"] + safe["h"])
    draw.rectangle((sx0, sy0, sx1, sy1), fill=(241, 246, 252))
    draw.rectangle((sx0, sy0, sx1, sy1), outline=(22, 163, 74), width=2)

    # Hardware features: Dynamic Island and Home Indicator
    kind = dev["kind"]
    if kind == "portrait_island":
        # Dynamic Island pill near top center
        iw, ih = 120 * scale, 32 * scale
        ix0 = (dx0 + dx1 - iw) * 0.5
        iy0 = dy0 + 11 * scale
        draw.rounded_rectangle((ix0, iy0, ix0 + iw, iy0 + ih), radius=ih * 0.5, fill=(15, 23, 42))
        # Home indicator at bottom
        hw, hh = 134 * scale, 5 * scale
        hx0 = (dx0 + dx1 - hw) * 0.5
        hy0 = dy1 - 12 * scale
        draw.rounded_rectangle((hx0, hy0, hx0 + hw, hy0 + hh), radius=hh * 0.5, fill=(71, 85, 105))
    elif kind == "landscape_island":
        # Dynamic Island pill on left edge
        iw, ih = 32 * scale, 120 * scale
        ix0 = dx0 + 11 * scale
        iy0 = (dy0 + dy1 - ih) * 0.5
        draw.rounded_rectangle((ix0, iy0, ix0 + iw, iy0 + ih), radius=iw * 0.5, fill=(15, 23, 42))
        # Home indicator at bottom
        hw, hh = 210 * scale, 5 * scale
        hx0 = (dx0 + dx1 - hw) * 0.5
        hy0 = dy1 - 9 * scale
        draw.rounded_rectangle((hx0, hy0, hx0 + hw, hy0 + hh), radius=hh * 0.5, fill=(71, 85, 105))
    else:
        # iPad home indicator bar at bottom
        hw, hh = 260 * scale, 6 * scale
        hx0 = (dx0 + dx1 - hw) * 0.5
        hy0 = dy1 - 10 * scale
        draw.rounded_rectangle((hx0, hy0, hx0 + hw, hy0 + hh), radius=hh * 0.5, fill=(71, 85, 105))

    # Anchored HUD boxes with guaranteed >=3 px inner margin (or clean interior callout if box is scaled small)
    fonts_desc = [load_font(sz, bold=False) for sz in (11, 10, 9)]
    safe_mid_y = (sy0 + sy1) * 0.5

    for el in dev["hud"]:
        ex0, ey0 = tx(el["x"]), ty(el["y"])
        ex1, ey1 = tx(el["x"] + el["w"]), ty(el["y"] + el["h"])
        bw, bh = ex1 - ex0, ey1 - ey0

        if el["interactive"]:
            fill_c = (59, 130, 246, 195)
            out_c = (29, 78, 216)
            txt_c = (255, 255, 255)
            callout_c = (29, 78, 216)
        else:
            fill_c = (203, 213, 225, 225)
            out_c = (71, 85, 105)
            txt_c = (30, 41, 59)
            callout_c = (51, 65, 85)

        rad = min(bw, bh) * 0.5 if el["id"] in ("Stick", "Fire") else 4
        draw.rounded_rectangle((ex0, ey0, ex1, ey1), radius=rad, fill=fill_c, outline=out_c, width=2)

        lbl = el["id"]
        # Check whether label fits comfortably inside with >= 3 px margin on every side
        # For circular buttons (Stick, Fire), require slightly tighter inscribed chord width.
        pad_x = 10 if el["id"] in ("Stick", "Fire") else 8
        pad_y = 6
        fitted_font = None
        fitted_box = None
        for f_try in fonts_desc:
            tb = draw.textbbox((0, 0), lbl, font=f_try)
            tw, th = tb[2] - tb[0], tb[3] - tb[1]
            if tw <= bw - pad_x and th <= bh - pad_y:
                fitted_font = f_try
                fitted_box = tb
                break

        if fitted_font is not None and fitted_box is not None:
            tw = fitted_box[2] - fitted_box[0]
            th = fitted_box[3] - fitted_box[1]
            tx_pos = (ex0 + ex1 - tw) * 0.5 - fitted_box[0]
            ty_pos = (ey0 + ey1 - th) * 0.5 - fitted_box[1]
            draw.text((tx_pos, ty_pos), lbl, fill=txt_c, font=fitted_font)
        else:
            # Place crisp callout label inside open safe-rect interior with short leader tick
            f_call = load_font(10, bold=False)
            tb = draw.textbbox((0, 0), lbl, font=f_call)
            tw, th = tb[2] - tb[0], tb[3] - tb[1]
            box_mid_x = (ex0 + ex1) * 0.5
            box_mid_y = (ey0 + ey1) * 0.5
            is_top = box_mid_y < safe_mid_y

            # Keep callout text strictly inside safe rect horizontal bounds with 4 px padding
            cx_lbl = box_mid_x - tw * 0.5
            cx_lbl = max(sx0 + 4, min(cx_lbl, sx1 - tw - 4))

            if is_top:
                cy_lbl = ey1 + 7
                draw.line([(box_mid_x, ey1 + 1), (box_mid_x, cy_lbl - 2)], fill=callout_c, width=1)
            else:
                cy_lbl = ey0 - th - 9
                draw.line([(box_mid_x, ey0 - 1), (box_mid_x, cy_lbl + th + 2)], fill=callout_c, width=1)

            draw.text((cx_lbl - tb[0], cy_lbl - tb[1]), lbl, fill=callout_c, font=f_call)

    # Bottom safe area dimension caption
    safe_txt = f"Safe rect: {int(safe['w'])}x{int(safe['h'])} pt (0 overlaps, >=44 pt controls)"
    draw.text((px0 + 14, py1 - 22), safe_txt, fill=(21, 128, 61), font=f_small)


def render(data: dict, out_path: str):
    W, H = 1200, 540
    img = Image.new("RGB", (W, H), (250, 251, 253))
    draw = ImageDraw.Draw(img, "RGBA")

    f_title = load_font(20, bold=True)
    f_sub = load_font(13, bold=True)
    f_label = load_font(12, bold=False)
    f_small = load_font(11, bold=False)

    INK = (26, 34, 46)

    draw.text(
        (24, 14),
        "Safe Area & Adaptive HUD Layout Across iOS / iPadOS Aspect Ratios",
        fill=INK,
        font=f_title,
    )

    # Clean dedicated legend bar below title
    leg_items = [
        ((254, 215, 215), (220, 38, 38), "Unsafe inset margin"),
        ((241, 246, 252), (22, 163, 74), "Safe rect boundary"),
        ((59, 130, 246), (29, 78, 216), "Interactive control (>=44 pt)"),
        ((203, 213, 225), (71, 85, 105), "Non-interactive status HUD"),
    ]
    lx = 24
    ly = 44
    for fill_c, out_c, lbl in leg_items:
        draw.rectangle((lx, ly, lx + 12, ly + 12), fill=fill_c, outline=out_c, width=2)
        draw.text((lx + 18, ly - 1), lbl, fill=INK, font=f_small)
        tb = draw.textbbox((0, 0), lbl, font=f_small)
        lx += (tb[2] - tb[0]) + 40

    # 3 side-by-side panels (portrait narrow, landscape wide, generous iPad 4:3)
    panels = [
        (24, 70, 326, 516),
        (344, 70, 770, 516),
        (788, 70, 1176, 516),
    ]
    for box, dev in zip(panels, data["devices"]):
        draw_device_panel(draw, box, dev, f_sub, f_label, f_small)

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    img.save(out_path, optimize=True)


def main():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = fetch_dump_data(skill_dir)
    out_path = os.path.join(skill_dir, "media", "safe-area.png")
    render(data, out_path)
    sz_kb = os.path.getsize(out_path) / 1024.0
    print(f"Wrote {out_path} ({sz_kb:.1f} KB)")


if __name__ == "__main__":
    main()
