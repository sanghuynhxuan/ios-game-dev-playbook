"""Renders media/dash-timeline.png: speed, i-frame window, recharge and input buffer for two dashes.
Uses the same constants as DashConfig in Dash.swift (computed analytically)."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "_common"))
from miniplot import Plot, COLORS

DUR, SPEED, RECH, IS, IE, BUF = 0.18, 14.0, 0.45, 0.02, 0.14, 0.12
starts = [0.0, 0.45]
presses = [(0.0, "ok"), (0.20, "lost"), (0.36, "buffered")]

pl = Plot(800, 420, (-0.05, 0.8), (-14, 21), "Dash timeline: 0.18 s dash, 0.12 s of i-frames, 0.45 s recharge, 0.12 s input buffer",
          "time (s)", "speed (units/s)", yticks=[0, 5, 10, 15, 20], margins=(70, 20, 44, 52))
for s in starts:
    pl.region(s + IS, s + IE, (252, 236, 205), 0, 21)
    pl.line([(s + DUR * k / 60, SPEED * (1.25 - 0.5 * k / 60)) for k in range(61)], COLORS[0], 3)
    pl.line([(s + DUR, SPEED * 0.75), (s + DUR, 0)], COLORS[0], 1.5)
    pl.text(s + (IS + IE) / 2, 20.6, "i-frames", anchor="ma", color=(170, 110, 20))
    pl.rect(s, -4.5, s + RECH, -3, fill=(225, 225, 225), outline=(120, 120, 120))
    pl.rect(s, -4.5, s + RECH * 0.999, -3, fill=None, outline=(120, 120, 120))
pl.text(0.225, -3.75, "recharge (0.45 s from the start of a dash)", anchor="mm")
pl.text(0.64, 9, "dash 2", anchor="lm", color=COLORS[0]); pl.text(0.09, 17.5, "dash 1", anchor="lm", dx=24, color=COLORS[0])
pl.rect(0.36, -7.5, 0.45, -6, fill=(210, 240, 210), outline=COLORS[2])
pl.text(0.405, -6.75, "buffer", anchor="mm", color=COLORS[2])
for t, kind in presses:
    c = {"ok": COLORS[2], "lost": COLORS[1], "buffered": COLORS[2]}[kind]
    pl.dashed((t, -13.5), (t, 19), c, 1.5)
    label = {"ok": "press: starts now", "lost": "press 0.25 s early: lost", "buffered": "press 0.09 s early: buffered"}[kind]
    ly = {"ok": -9.5, "lost": -11.3, "buffered": -13.1}[kind]
    pl.text(t, ly, label, anchor="lm", dx=5, color=c)
pl.save(os.path.join(os.path.dirname(__file__), "media", "dash-timeline.png"))
