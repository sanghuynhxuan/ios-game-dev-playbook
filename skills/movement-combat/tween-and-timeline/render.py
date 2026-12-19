"""Renders media/timeline-gantt.png: a timeline with sequenced and parallel tracks and their value curves.
Mirrors Tween.swift (ease quadOut / cubicOut / linear subset)."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "_common"))
from miniplot import Plot, COLORS, LIGHT

E = {"linear": lambda t: t, "quadOut": lambda t: 1 - (1 - t) ** 2, "cubicOut": lambda t: 1 - (1 - t) ** 3}
def val(tw, t):
    f, to, dur, delay, ease, rep, yoyo = tw
    local = t - delay
    if local <= 0: return f
    cyc = int(local / dur); p = local / dur - cyc
    if rep > 0 and cyc >= rep: cyc, p = rep - 1, 1
    if yoyo and cyc % 2: p = 1 - p
    return f + (to - f) * E[ease](p)

# (name, start, tween=(from,to,duration,delay,ease,repeat,yoyo))
tracks = [("alpha  0 to 1, 0.4 s, linear", 0.0, (0, 1, 0.4, 0, "linear", 1, False)),
          ("x  0 to 100, 1 s, cubicOut", 0.0, (0, 100, 1.0, 0, "cubicOut", 1, False)),
          ("scale  1 to 1.5, 0.3 s, yoyo x4 (after a 0.3 s wait)", 1.3, (1, 1.5, 0.3, 0, "quadOut", 4, True)),
          ("x  100 to 0, 1.2 s, quadOut (after scale)", 2.5, (100, 0, 1.2, 0, "quadOut", 1, False))]
pl = Plot(800, 360, (0, 4), (0, 4), "Timeline: append, parallel, wait. Bars = track extent, curve = value (normalised per lane)",
          "time (s)", "", margins=(20, 20, 44, 46), yticks=[])
for i, (name, start, tw) in enumerate(tracks):
    lane_y = 3.0 - i * 0.95 + 0.0
    dur = tw[3] + tw[2] * tw[5]
    pl.rect(start, lane_y - 0.05, start + dur, lane_y + 0.75, fill=LIGHT[i % 5], outline=COLORS[i % 5], width=1)
    lo, hi = min(tw[0], tw[1]), max(tw[0], tw[1])
    pts = []
    for k in range(201):
        t = start + dur * k / 200
        pts.append((t, lane_y + 0.05 + (val(tw, t - start) - lo) / (hi - lo) * 0.6))
    pl.line(pts, COLORS[i % 5], 2.5)
    pl.text(start + 0.03, lane_y + 0.7, name, anchor="la", dx=2, dy=1)
pl.dashed((1.3, 0), (1.3, 4), (120, 120, 120), 1.2); pl.text(1.3, 0.05, "wait 1.0 to 1.3", anchor="lb", dx=4)
pl.dashed((2.5, 0), (2.5, 4), (200, 60, 60), 1.2); pl.text(2.5, 0.05, "marker", anchor="lb", dx=4, color=(200, 60, 60))
pl.save(os.path.join(os.path.dirname(__file__), "media", "timeline-gantt.png"))
