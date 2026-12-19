"""LOD level over time for a camera oscillating around a boundary, with and without hysteresis."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
from PIL import Image
import viz

th = [0.30, 0.10, 0.03]
def run(hyst, s_series):
    cur, out = 0, []
    for s in s_series:
        while cur < len(th) and s < th[cur]: cur += 1
        while cur > 0 and s >= th[cur - 1] * (1 + hyst): cur -= 1
        out.append(cur)
    return np.array(out)

t = np.arange(0, 400)
# camera drifts away slowly while wobbling (walking bob): distance 6 -> 14, fraction ~ 1/d
dist = 6 + t * 0.02 + 0.55 * np.sin(t * 0.35)
s = 1.9 / dist * 0.55
a, b = run(0.0, s), run(0.10, s)
sw = lambda x: int(np.sum(np.diff(x) != 0))
p1 = viz.plot([dict(x=t, y=s, color=viz.GRAY, label="screen fraction", width=2)],
              (0, 400), (0.0, 0.35), "Object size on screen while the camera walks away and bobs", "frame", "screen fraction",
              size=(760, 260), hlines=[(0.30, viz.RED), (0.10, viz.RED), (0.03, viz.RED)])
p2 = viz.plot([dict(x=t, y=a, color=viz.ORANGE, label="no hysteresis: %d switches" % sw(a), width=2)],
              (0, 400), (-0.25, 3.25), "LOD level (0 = best)", "frame", "LOD", size=(760, 220))
p3 = viz.plot([dict(x=t, y=b, color=viz.BLUE, label="10%% hysteresis: %d switches" % sw(b), width=2)],
              (0, 400), (-0.25, 3.25), "LOD level with a 10% band", "frame", "LOD", size=(760, 220))
out = viz.tile([p1, p2, p3], 1)
viz.save(out, os.path.join(viz.media_dir(__file__), "lod-hysteresis.png"))
print("switches", sw(a), sw(b))
