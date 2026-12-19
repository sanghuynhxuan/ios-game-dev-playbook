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
        exe = os.path.join(td, "music_dump")
        cmd = [
            "swiftc", "-O", "-swift-version", "5",
            os.path.join(skill_dir, "AdaptiveMusicDirector.swift"),
            os.path.join(skill_dir, "main.swift"),
            "-o", exe,
        ]
        subprocess.run(cmd, check=True)
        out = subprocess.check_output([exe, "--dump"], text=True)
        return json.loads(out)


def text_width(draw, text, font):
    bbox = draw.textbbox((0, 0), text, font=font)
    return bbox[2] - bbox[0]


def draw_dashed_line(draw, x0, y0, x1, y1, color, dash=6, gap=5, width=2):
    dx = x1 - x0
    dy = y1 - y0
    dist = float(np.hypot(dx, dy))
    if dist < 1e-6:
        return
    ux, uy = dx / dist, dy / dist
    d = 0.0
    while d < dist:
        e = min(d + dash, dist)
        draw.line([(x0 + ux * d, y0 + uy * d), (x0 + ux * e, y0 + uy * e)], fill=color, width=width)
        d += dash + gap


def draw_polyline(draw, pts, color, width=3, dashed=False):
    if not dashed:
        draw.line(pts, fill=color, width=width, joint="curve")
    else:
        for i in range(0, len(pts) - 1, 2):
            if i + 1 < len(pts):
                draw.line([pts[i], pts[i + 1]], fill=color, width=width)


def main():
    skill_dir = os.path.dirname(os.path.abspath(__file__))
    data = fetch_swift_dump(skill_dir)

    W, H = 1140, 660
    bg = (14, 18, 27)
    card = (22, 28, 41)
    border = (52, 65, 88)
    beat_grid = (30, 38, 54)
    bar_grid = (58, 72, 98)
    text_hi = (236, 241, 250)
    text_mid = (165, 179, 204)
    text_dim = (122, 138, 166)

    c_cyan = (64, 196, 232)
    c_coral = (238, 96, 92)
    c_green = (72, 204, 138)
    c_amber = (242, 182, 64)
    c_purple = (166, 126, 244)
    c_white = (220, 228, 242)

    img = Image.new("RGB", (W, H), bg)
    draw = ImageDraw.Draw(img)

    f_title = load_font(22, bold=True)
    f_sub = load_font(14, bold=False)
    f_head = load_font(16, bold=True)
    f_label = load_font(12, bold=True)
    f_small = load_font(11, bold=False)

    bpm = data["bpm"]
    bpb = data["beats_per_bar"]
    ts = np.asarray(data["t"], dtype=float)
    t_max = 16.0

    draw.text((24, 14), "Adaptive Music Director: Quantized Crossfades, Stingers & Vertical Stems", fill=text_hi, font=f_title)
    draw.text((24, 43), f"Live trace from AdaptiveMusicDirector.swift --dump ({bpm:.0f} BPM, {bpb}/4 time, 0.5 s/beat, 2.0 s/bar)", fill=text_mid, font=f_sub)

    # Top and bottom cards
    top_card = (24, 72, W - 24, 368)
    bot_card = (24, 384, W - 24, 646)
    draw.rounded_rectangle(top_card, radius=10, fill=card, outline=border, width=2)
    draw.rounded_rectangle(bot_card, radius=10, fill=card, outline=border, width=2)

    px0, px1 = 92, W - 48

    def tx(t_val):
        return px0 + (t_val / t_max) * (px1 - px0)

    def draw_musical_grid(y0, y1, show_bar_labels=True):
        # Beat lines every 0.5s, bar lines every 2.0s
        for b in range(0, 33):
            t_b = b * 0.5
            x = tx(t_b)
            is_bar = (b % bpb == 0)
            draw.line([(x, y0), (x, y1)], fill=bar_grid if is_bar else beat_grid, width=2 if is_bar else 1)
            if is_bar and show_bar_labels:
                bar_idx = b // bpb
                lbl = f"Bar {bar_idx}"
                lw = text_width(draw, lbl, f_small)
                draw.text((x - lw / 2, y1 + 5), lbl, fill=text_mid, font=f_small)
                sec_lbl = f"{t_b:.0f}s"
                sw = text_width(draw, sec_lbl, f_small)
                draw.text((x - sw / 2, y1 + 19), sec_lbl, fill=text_dim, font=f_small)
        # Horizontal gain ticks
        for tick in [0.0, 0.25, 0.5, 0.75, 1.0]:
            y = y1 - tick * (y1 - y0)
            draw.line([(px0, y), (px1, y)], fill=beat_grid, width=1)
            lbl = f"{tick:.2f}"
            lw = text_width(draw, lbl, f_small)
            draw.text((px0 - lw - 8, y - 6), lbl, fill=text_mid, font=f_small)
        draw.line([(px0, y0), (px0, y1)], fill=text_dim, width=2)
        draw.line([(px0, y1), (px1, y1)], fill=text_dim, width=2)

    # ---------------- TOP PANEL: State Crossfades & Stingers ----------------
    draw.text((40, 82), "1. Bar-Quantized Equal-Power Crossfades & Beat-Snapped Stingers", fill=text_hi, font=f_head)

    # Dedicated legend row below title (zero overlap)
    top_legend = [
        ("Explore", c_cyan),
        ("Combat", c_coral),
        ("Victory", c_green),
        ("RMS Power (a^2+b^2=1)", c_white),
        ("Queued State Req", c_purple),
        ("Stinger Hit", c_amber),
    ]
    lx = 42
    ly_leg = 109
    for lab, col in top_legend:
        if lab == "Stinger Hit":
            draw.polygon([(lx + 6, ly_leg - 5), (lx + 11, ly_leg), (lx + 6, ly_leg + 5), (lx + 1, ly_leg)], fill=col)
        else:
            draw.line([(lx, ly_leg), (lx + 14, ly_leg)], fill=col, width=3)
        draw.text((lx + 19, ly_leg - 6), lab, fill=text_mid, font=f_small)
        lx += text_width(draw, lab, f_small) + 34

    ty0, ty1 = 150, 322
    draw.text((34, 136), "Gain", fill=text_mid, font=f_small)

    def ty(v):
        return ty1 - v * (ty1 - ty0)

    # Highlight crossfade zones softly before grid
    for x_start, x_end in [(4.0, 6.0), (12.0, 14.0)]:
        draw.rectangle((tx(x_start), ty0, tx(x_end), ty1), fill=(30, 38, 56))
    draw_musical_grid(ty0, ty1, show_bar_labels=True)

    # Cue request markers (label sits cleanly above the 1.00 axis)
    for cue in data["cues"]:
        rx = tx(cue["req_t"])
        fx = tx(cue["fire_t"])
        draw_dashed_line(draw, rx, ty0 - 4, rx, ty1, c_purple, dash=4, gap=4, width=2)
        draw.line([(rx, ty0 - 5), (fx - 3, ty0 - 5)], fill=c_purple, width=2)
        draw.polygon([(fx, ty0 - 5), (fx - 7, ty0 - 9), (fx - 7, ty0 - 1)], fill=c_purple)
        lbl = f"{cue['label']} @{cue['req_t']:.1f}s -> {cue['fire_t']:.0f}s"
        draw.text((rx, ty0 - 22), lbl, fill=c_purple, font=f_small)

    # Curves
    pts_rms = [(tx(t), ty(v)) for t, v in zip(ts[::4], data["rms_power"][::4])]
    pts_exp = [(tx(t), ty(v)) for t, v in zip(ts[::2], data["explore"][::2])]
    pts_com = [(tx(t), ty(v)) for t, v in zip(ts[::2], data["combat"][::2])]
    pts_vic = [(tx(t), ty(v)) for t, v in zip(ts[::2], data["victory"][::2])]

    draw_polyline(draw, pts_rms, c_white, width=2, dashed=True)
    draw_polyline(draw, pts_exp, c_cyan, width=3)
    draw_polyline(draw, pts_com, c_coral, width=3)
    draw_polyline(draw, pts_vic, c_green, width=3)

    # Annotate 0.707 equal-power crossover cleanly in open space left of curves with leader tick
    cx5 = tx(5.0)
    cy7 = ty(0.7071)
    draw.ellipse((cx5 - 4, cy7 - 4, cx5 + 4, cy7 + 4), fill=text_hi)
    eq_lbl = "0.707 (0 dB)"
    eq_w = text_width(draw, eq_lbl, f_small)
    lbl_right = tx(4.30)
    draw.line([(lbl_right + 4, cy7), (cx5 - 6, cy7)], fill=text_hi, width=1)
    draw.text((lbl_right - eq_w, cy7 - 6), eq_lbl, fill=text_hi, font=f_small)

    # Beat-quantized stinger pins (clean non-overlapping heights)
    stinger_ys = [0.82, 0.64, 0.78]
    for idx, st in enumerate(data["stingers"]):
        sx = tx(st["scheduled_time"])
        sy = ty(stinger_ys[idx % len(stinger_ys)])
        draw_dashed_line(draw, sx, sy + 7, sx, ty1, c_amber, dash=3, gap=3, width=2)
        draw.polygon([(sx, sy - 7), (sx + 7, sy), (sx, sy + 7), (sx - 7, sy)], fill=c_amber, outline=(20, 24, 34))
        slbl = f"{st['id']} ({st['scheduled_time']:.1f}s)"
        if idx == 2:
            # Place label to the left of the pin so it stays well clear of Bar 6 crossfade
            sw = text_width(draw, slbl, f_small)
            draw.text((sx - sw - 10, sy - 6), slbl, fill=c_amber, font=f_small)
        else:
            draw.text((sx + 10, sy - 6), slbl, fill=c_amber, font=f_small)

    # ---------------- BOTTOM PANEL: Vertical Stem Mixer ----------------
    draw.text((40, 394), "2. Vertical Intensity Stem Mixer (Half-Life = 0.35 s Smoothing)", fill=text_hi, font=f_head)

    bot_legend = [
        ("Intensity Input", c_white),
        ("Bass (0.15-0.45)", c_cyan),
        ("Drums (0.35-0.70)", c_amber),
        ("Lead / Brass (0.65-0.95)", c_coral),
    ]
    lx = 42
    ly_bot = 420
    for lab, col in bot_legend:
        draw.line([(lx, ly_bot), (lx + 14, ly_bot)], fill=col, width=3)
        draw.text((lx + 19, ly_bot - 6), lab, fill=text_mid, font=f_small)
        lx += text_width(draw, lab, f_small) + 34

    by0, by1 = 442, 602
    draw_musical_grid(by0, by1, show_bar_labels=True)
    draw.text((34, 428), "Gain", fill=text_mid, font=f_small)

    def by(v):
        return by1 - v * (by1 - by0)

    pts_int = [(tx(t), by(v)) for t, v in zip(ts[::4], data["intensity"][::4])]
    pts_bas = [(tx(t), by(v)) for t, v in zip(ts[::2], data["bass"][::2])]
    pts_drm = [(tx(t), by(v)) for t, v in zip(ts[::2], data["drums"][::2])]
    pts_led = [(tx(t), by(v)) for t, v in zip(ts[::2], data["lead"][::2])]

    draw_polyline(draw, pts_int, c_white, width=2, dashed=True)
    draw_polyline(draw, pts_bas, c_cyan, width=3)
    draw_polyline(draw, pts_drm, c_amber, width=3)
    draw_polyline(draw, pts_led, c_coral, width=3)

    out_dir = os.path.join(skill_dir, "media")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "adaptive-music.png")
    img.save(out_path, optimize=True)
    kb = os.path.getsize(out_path) / 1024.0
    print(f"wrote {out_path} ({kb:.1f} KB)")


if __name__ == "__main__":
    main()
