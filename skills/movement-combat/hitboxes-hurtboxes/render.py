"""Renders media/frame-data-strip.png: a frame-data strip for an 18 frame slash and the hitbox on each active frame.
The numbers match main.swift (startup 5, active 3, recovery 10, sweeping hitboxes, a dummy at x 1.3 to 1.7)."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "_common"))
from miniplot import font, COLORS
from PIL import Image, ImageDraw

S, W, H = 2, 900, 430
im = Image.new("RGB", (W * S, H * S), "white"); d = ImageDraw.Draw(im)
F, FB, FS = font(14 * S), font(18 * S), font(12 * S)

START, ACT, REC = 5, 3, 10
boxes = [(0.5, 0.2, 0.6, 0.5), (0.6, 0.1, 0.9, 0.7), (0.7, 0.0, 1.1, 0.9)]
dummy = (1.3, 0.0, 0.4, 1.0)
def ov(a, b): return a[0] < b[0] + b[2] and a[0] + a[2] > b[0] and a[1] < b[1] + b[3] and a[1] + a[3] > b[1]

d.text((20 * S, 14 * S), "Frame data strip: startup 5, active 3, recovery 10 (18 frames at 60 Hz)", font=FB, fill=(20, 20, 20))

# strip
x0, y0, cw, ch = 30, 70, 45, 56
cols = {"s": (170, 205, 240), "a": (235, 110, 100), "r": (205, 205, 205)}
for i in range(START + ACT + REC):
    k = "s" if i < START else ("a" if i < START + ACT else "r")
    d.rectangle([((x0 + i * cw) * S, y0 * S), ((x0 + (i + 1) * cw) * S, (y0 + ch) * S)], fill=cols[k], outline=(60, 60, 60), width=S)
    d.text(((x0 + i * cw + cw / 2) * S, (y0 + ch / 2) * S), str(i), font=F, fill=(20, 20, 20), anchor="mm")
def bracket(a, b, label, col):
    xa, xb = x0 + a * cw, x0 + b * cw
    d.line([(xa * S, (y0 - 10) * S), (xb * S, (y0 - 10) * S)], fill=col, width=3 * S)
    d.text(((xa + xb) / 2 * S, (y0 - 14) * S), label, font=F, fill=col, anchor="ms")
bracket(0, START, "startup (5)", (60, 110, 180)); bracket(START, START + ACT, "active (3)", (190, 50, 40)); bracket(START + ACT, START + ACT + REC, "recovery (10)", (90, 90, 90))
d.text((x0 * S, (y0 + ch + 18) * S), "hit-stun 14 frames. Hit on last active frame (7): advantage = 14 - 10 = +4. Hit on first (5): 14 - (2 + 10) = +2.", font=F, fill=(40, 40, 40))

# mini diagrams for each active frame
px = 95.0
gy = 395
for n, bx in enumerate(boxes):
    left = 70 + n * 285
    d.text((left * S, 230 * S), "frame %d (active %d of 3)" % (START + n, n + 1), font=F, fill=(20, 20, 20))
    def R(r, fill=None, outline=None, wd=2):
        d.rectangle([((left + r[0] * px) * S, (gy - (r[1] + r[3]) * px) * S), ((left + (r[0] + r[2]) * px) * S, (gy - r[1] * px) * S)],
                    fill=fill, outline=outline, width=wd * S)
    d.line([((left - 10) * S, gy * S), ((left + 255) * S, gy * S)], fill=(120, 120, 120), width=2 * S)
    R((-0.35, 0.0, 0.5, 1.0), fill=(200, 235, 205), outline=(40, 140, 60))          # attacker hurtbox
    R(dummy, fill=(255, 245, 190), outline=(200, 160, 0))                            # target hurtbox
    hit = ov(bx, dummy)
    R(bx, outline=(210, 40, 40), wd=3)
    first = (n == 1)
    msg = ("HIT (first overlap)" if first else ("miss" if not hit else "overlap, already hit: ignored"))
    d.text(((left + 125) * S, (gy + 22) * S), msg, font=F, fill=(190, 40, 40) if first else (90, 90, 90), anchor="mm")
# legend
lx, ly = 40, 180
for i, (c, o, t) in enumerate([((200, 235, 205), (40, 140, 60), "attacker hurtbox"), ((255, 245, 190), (200, 160, 0), "target hurtbox"), (None, (210, 40, 40), "attack hitbox (changes per frame)")]):
    d.rectangle([((lx + i * 190) * S, ly * S), ((lx + i * 190 + 22) * S, (ly + 14) * S)], fill=c, outline=o, width=2 * S)
    d.text(((lx + i * 190 + 28) * S, (ly + 7) * S), t, font=FS, fill=(40, 40, 40), anchor="lm")
im.resize((W, H), Image.LANCZOS).save(os.path.join(os.path.dirname(__file__), "media", "frame-data-strip.png"), optimize=True)
