"""Renders media/easing-contact-sheet.png: all 16 curves on a 4x4 sheet. Mirrors Easing.swift."""
import math, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "_common"))
from miniplot import Plot, COLORS
from PIL import Image

c1 = 1.70158; c2 = c1 * 1.525; c3 = c1 + 1
def bounce(t):
    n1, d1 = 7.5625, 2.75
    if t < 1 / d1: return n1 * t * t
    if t < 2 / d1: u = t - 1.5 / d1; return n1 * u * u + 0.75
    if t < 2.5 / d1: u = t - 2.25 / d1; return n1 * u * u + 0.9375
    u = t - 2.625 / d1; return n1 * u * u + 0.984375
CURVES = [
 ("linear", lambda t: t), ("quadIn", lambda t: t * t), ("quadOut", lambda t: 1 - (1 - t) ** 2),
 ("quadInOut", lambda t: 2 * t * t if t < .5 else 1 - (-2 * t + 2) ** 2 / 2),
 ("cubicIn", lambda t: t ** 3), ("cubicOut", lambda t: 1 - (1 - t) ** 3),
 ("cubicInOut", lambda t: 4 * t ** 3 if t < .5 else 1 - (-2 * t + 2) ** 3 / 2),
 ("sineInOut", lambda t: -(math.cos(math.pi * t) - 1) / 2),
 ("expoOut", lambda t: 1 if t == 1 else 1 - 2 ** (-10 * t)), ("circOut", lambda t: math.sqrt(max(0, 1 - (t - 1) ** 2))),
 ("backIn", lambda t: c3 * t ** 3 - c1 * t * t), ("backOut", lambda t: 1 + c3 * (t - 1) ** 3 + c1 * (t - 1) ** 2),
 ("backInOut", lambda t: (2 * t) ** 2 * ((c2 + 1) * 2 * t - c2) / 2 if t < .5 else ((2 * t - 2) ** 2 * ((c2 + 1) * (t * 2 - 2) + c2) + 2) / 2),
 ("elasticOut", lambda t: t if t in (0, 1) else 2 ** (-10 * t) * math.sin((t * 10 - .75) * (2 * math.pi / 3)) + 1),
 ("bounceOut", bounce), ("springOut", lambda t: 1 - math.exp(-6 * t) * math.cos(2 * math.pi * 1.5 * t)),
]
W, H = 230, 190
sheet = Image.new("RGB", (W * 4, H * 4), "white")
for i, (name, f) in enumerate(CURVES):
    pl = Plot(W, H, (0, 1), (-0.3, 1.4), name, "", "", margins=(34, 10, 34, 26), xticks=[0, 0.5, 1], yticks=[0, 1])
    pl.dashed((0, 1), (1, 1), (170, 170, 170), 1)
    pl.line([(k / 200, f(k / 200)) for k in range(201)], COLORS[i % 5], 2.5)
    sheet.paste(pl.image(), ((i % 4) * W, (i // 4) * H))
sheet.save(os.path.join(os.path.dirname(__file__), "media", "easing-contact-sheet.png"), optimize=True)
