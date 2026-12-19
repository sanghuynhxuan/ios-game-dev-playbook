"""Thermal model: temperature, clock scale and resulting frame time; and a frame time histogram with percentiles."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
from PIL import Image, ImageDraw
import viz

amb, T, R, tau, t0, t1, ms = 25.0, 25.0, 12.0, 120.0, 38.0, 46.0, 0.5
temps, scales = [], []
for s in range(1800):
    sc = 1.0 if T <= t0 else max(ms, 1 - (1 - ms) * (T - t0) / (t1 - t0))
    T += (1.8 * sc * R - (T - amb)) / tau
    temps.append(T); scales.append(sc)
t = np.arange(1800) / 60
work_ms = 15.0 / np.array(scales)           # a frame that needs 15 ms at full clock
shown = np.ceil(work_ms / (1000 / 60)) * (1000 / 60)
p1 = viz.plot([dict(x=t, y=temps, color=viz.RED, label="temperature (C)", width=3)], (0, 30), (20, 50), "Thermal model (guessed constants)", "minutes", "degrees C", size=(520, 300), hlines=[(38, viz.GRAY)])
p2 = viz.plot([dict(x=t, y=work_ms, color=viz.ORANGE, label="GPU work (ms)", width=2), dict(x=t, y=shown, color=viz.BLUE, label="presented frame time (ms)", width=3)],
              (0, 30), (0, 40), "A 15 ms frame falls to 30 fps once the clock drops", "minutes", "ms", size=(520, 300), hlines=[(16.67, viz.GRAY)])
rng = np.random.default_rng(1)
ft = np.concatenate([rng.normal(12, 0.8, 1980), rng.normal(30, 6, 20)])
pc = {p: np.percentile(ft, p) for p in (50, 95, 99, 99.9)}
h, edges = np.histogram(ft, bins=np.linspace(8, 50, 85))
p3 = viz.plot([dict(x=edges[:-1], y=np.maximum(h, 0.8), color=viz.BLUE, label="frames", width=2)], (8, 50), (0.8, 3000), "Frame time distribution (2000 synthetic frames)", "ms", "count", size=(520, 300), logy=True,
              hlines=[])
d = ImageDraw.Draw(p3)
for p, c in ((50, viz.GREEN), (99, viz.ORANGE), (99.9, viz.RED)):
    x = 70 + (pc[p] - 8) / 42 * (520 - 70 - 16); d.line([(x, 34), (x, 248)], fill=c, width=2)
    viz.text(d, (x + 3, 100 + (0 if p == 50 else 20 if p == 99 else 40)), "p%g %.1f ms" % (p, pc[p]), 11, c)
note = Image.new("RGB", (520, 300), (255, 255, 255)); dn = ImageDraw.Draw(note)
for i, (s, c) in enumerate([("Average hides hitches: use p95, p99, p99.9.", viz.INK), ("60 fps budget: 16.7 ms. 120 fps: 8.3 ms.", viz.INK),
                            ("Pipelined: frame = max(CPU, GPU).", viz.INK), ("17 ms of work on 60 Hz shows at 33 ms.", viz.RED),
                            ("Thermal constants are guesses:", viz.GRAY), ("fit them from a real 10 minute run.", viz.GRAY)]):
    viz.text(dn, (20, 30 + i * 28), s, 14, c)
viz.save(viz.tile([p1, p2, p3, note], 2), os.path.join(viz.media_dir(__file__), "frame-budget.png"))
