"""Renders media/bouncing-ball.gif: left a rigid ball, right the same physics with squash and stretch.
SquashSpring below mirrors Squash.swift."""
import math, os
from PIL import Image, ImageDraw, ImageFont

K, ZETA, MINA, MAXA = 400.0, 0.35, -0.5, 0.6

class Spring:
    def __init__(self): self.a = 0.0; self.v = 0.0
    def snap(self, a): self.a = min(max(a, MINA), MAXA); self.v = 0.0
    def step(self, dt, target=0.0):
        n = max(1, math.ceil(dt * 240 - 1e-9)); h = dt / n; c = 2 * ZETA * math.sqrt(K)
        for _ in range(n):
            self.v += (-K * (self.a - target) - c * self.v) * h
            self.a += self.v * h
            if self.a < MINA: self.a = MINA; self.v = max(self.v, 0)
            if self.a > MAXA: self.a = MAXA; self.v = min(self.v, 0)

G, E, VREF, DT = 22.0, 0.78, 13.0, 0.02    # gravity, bounciness, reference impact speed, 50 Hz sim

def simulate(seconds, squash):
    y, vy, sp, out = 2.4, 0.0, Spring(), []     # y = bottom of the ball
    for i in range(int(seconds / DT)):
        vy -= G * DT; y += vy * DT
        if y <= 0 and vy < 0:
            y = 0.0
            if squash: sp.snap(-0.45 * min(-vy / VREF, 1))
            vy = -vy * E
            if vy < 1.5: vy = 0.0
        target = 0.38 * min(abs(vy) / VREF, 1) if (squash and y > 0) else 0.0
        if squash: sp.step(DT, target)
        out.append((y, sp.a))
    return out

W, H, S, PX, FLOOR = 360, 300, 2, 62.0, 250
R = 0.55
rigid, soft = simulate(3.6, False), simulate(3.6, True)

def draw(y, a, cx, squash, label, d):
    along = 1 + a if squash else 1.0
    across = 1 / along
    ry, rx = R * PX * along, R * PX * across
    bottom = FLOOR - y * PX
    cy = bottom - ry
    d.ellipse([((cx - rx) * S, (cy - ry) * S), ((cx + rx) * S, (cy + ry) * S)], fill=(230, 110, 40), outline=(120, 50, 10), width=2 * S)
    d.ellipse([((cx - rx * 0.55) * S, (cy - ry * 0.6) * S), ((cx - rx * 0.1) * S, (cy - ry * 0.2) * S)], fill=(250, 170, 110))
    # shadow
    sh = max(0.35, 1 - y * 0.22)
    d.ellipse([((cx - R * PX * sh) * S, (FLOOR + 3) * S), ((cx + R * PX * sh) * S, (FLOOR + 11) * S)], fill=(205, 205, 205))
    d.text((cx * S, 276 * S), label, font=F, fill=(40, 40, 40), anchor="mm")

try: F = ImageFont.load_default(size=15 * S)
except TypeError: F = ImageFont.load_default()

frames = []
for i in range(0, len(rigid), 2):
    im = Image.new("RGB", (W * S, H * S), (250, 250, 250)); d = ImageDraw.Draw(im)
    d.rectangle([(0, FLOOR * S), (W * S, H * S)], fill=(225, 225, 225))
    d.line([(0, FLOOR * S), (W * S, FLOOR * S)], fill=(120, 120, 120), width=2 * S)
    draw(rigid[i][0], rigid[i][1], 95, False, "rigid", d)
    draw(soft[i][0], soft[i][1], 265, True, "squash and stretch", d)
    frames.append(im.resize((W, H), Image.LANCZOS))
pal = frames[0].convert("P", palette=Image.ADAPTIVE, colors=48)
frames = [f.quantize(palette=pal, dither=Image.Dither.NONE) for f in frames]
frames[0].save(os.path.join(os.path.dirname(__file__), "media", "bouncing-ball.gif"), save_all=True,
               append_images=frames[1:], duration=40, loop=0, optimize=True, disposal=1)
