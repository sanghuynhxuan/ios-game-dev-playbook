"""Renders media/combo-timeline.png: a three move chain with cancel windows and buffered inputs.
The update loop mirrors ComboState.update in Combo.swift."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "_common"))
from miniplot import Plot, COLORS

MOVES = [(0.10, 0.10, 0.25, 0.20, 0.38), (0.10, 0.10, 0.25, 0.20, 0.38), (0.15, 0.12, 0.40, 0.27, 0.27)]
BUF, DT = 0.15, 1 / 240
presses = [0.0, 0.10, 0.50, 1.00]

idx, t_in, buf, now, starts = None, 0.0, 0.0, 0.0, []
pend = list(presses)
while now < 1.9:
    pressed = False
    while pend and pend[0] <= now + 1e-9: pressed = True; pend.pop(0)
    buf = BUF if pressed else max(0.0, buf - DT)
    if idx is not None:
        t_in += DT
        su, ac, rc, cf, ct = MOVES[idx]
        if buf > 0 and cf <= t_in <= ct and idx + 1 < len(MOVES):
            idx += 1; t_in = 0; buf = 0; starts.append((now, idx)); now += DT; continue
        if t_in >= su + ac + rc: idx = None
    if idx is None and buf > 0:
        idx, t_in, buf = 0, 0.0, 0.0; starts.append((now, 0))
    now += DT

pl = Plot(820, 400, (-0.05, 1.9), (0, 5), "Combo chain: presses at 0, 0.10, 0.50 and 1.00 s (buffer 0.15 s)", "time (s)", "",
          yticks=[], margins=(20, 20, 44, 52))
names = ["S1", "S2", "FIN"]
for i, (st, k) in enumerate(starts):
    su, ac, rc, cf, ct = MOVES[k]
    y0, y1 = 3.1, 4.4
    pl.rect(st, y0, st + su, y1, fill=(190, 215, 240), outline=(60, 90, 130))
    pl.rect(st + su, y0, st + su + ac, y1, fill=(235, 120, 110), outline=(130, 40, 40))
    pl.rect(st + su + ac, y0, st + su + ac + rc, y1, fill=(215, 215, 215), outline=(110, 110, 110))
    pl.text(st + 0.02, y1 - 0.08, names[k], anchor="la", dx=2)
    if ct > cf:
        pl.rect(st + cf, 2.7, st + ct, 3.0, fill=(205, 235, 205), outline=COLORS[2])
        pl.text(st + (cf + ct) / 2, 2.85, "cancel", anchor="mm", color=(30, 100, 30))
    else:
        pl.text(st + 0.3, 2.85, "no follow-up", anchor="mm", color=(110, 110, 110))
pl.text(0.01, 4.9, "blue startup, red active, gray recovery, S1 and S2 are slashes, FIN is the finisher", anchor="la", color=(80, 80, 80), dx=2)
labels = {0.0: "press: starts S1", 0.10: "early press: buffered, fires at 0.20", 0.50: "press: starts FIN", 1.00: "press in FIN: buffered"}
for j, p in enumerate(presses):
    pl.rect(p, 1.2, p + BUF, 1.5, fill=(210, 240, 210), outline=COLORS[2])
    pl.dashed((p, 0.2), (p, 2.7), COLORS[2], 1.3)
    pl.text(p, (2.2, 0.9, 2.2, 0.9)[j], labels[p], anchor="lm", dx=5, color=(30, 100, 30))
pl.text(1.88, 0.4, "FIN ends at 1.17: buffered press starts a NEW combo", anchor="rm", color=COLORS[1])
pl.save(os.path.join(os.path.dirname(__file__), "media", "combo-timeline.png"))
print(starts)
