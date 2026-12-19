"""Draw calls and CPU cost vs object count, from the counting model in Instancing.swift (guessed per-call costs)."""
import sys, os
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "_common"))
import numpy as np
from PIL import Image
import viz

n = np.logspace(1, 4.3, 60)
meshes_materials = 6                       # 6 groups, like the forest in main.swift
calls_naive = n
calls_inst = np.full_like(n, meshes_materials) + np.ceil(n / 6 / 4096) * 0     # one call per group while under the cap
per_call_us, per_inst_us = 15.0, 0.05      # GUESSES: measure on your device
ms_naive = (calls_naive * per_call_us + n * per_inst_us) / 1000
ms_inst = (calls_inst * per_call_us + n * per_inst_us) / 1000
p1 = viz.plot([dict(x=n, y=calls_naive, color=viz.ORANGE, label="one draw per object", width=3),
               dict(x=n, y=calls_inst, color=viz.BLUE, label="instanced (6 groups)", width=3)],
              (10, 20000), (1, 30000), "Draw calls per frame", "objects in the scene", "draw calls", size=(520, 360), logx=True, logy=True)
p2 = viz.plot([dict(x=n, y=ms_naive, color=viz.ORANGE, label="one draw per object", width=3),
               dict(x=n, y=ms_inst, color=viz.BLUE, label="instanced", width=3)],
              (10, 20000), (0.001, 1000), "CPU submission time (model, guessed costs)", "objects in the scene", "ms per frame", size=(520, 360),
              logx=True, logy=True, hlines=[(16.6, viz.RED), (8.3, viz.GRAY)])
from PIL import ImageDraw
d = ImageDraw.Draw(p2); viz.text(d, (508, 108), "16.6 ms", 11, viz.RED, "ra"); viz.text(d, (508, 141), "8.3 ms", 11, viz.GRAY, "ra")
out = viz.tile([p1, p2], 2)
out2 = Image.new("RGB", (out.width, out.height + 20), (245, 246, 249)); out2.paste(out, (0, 0))
d2 = ImageDraw.Draw(out2); viz.text(d2, (out.width // 2, out.height + 4), "Costs: %g us per draw call, %g us per instance (guesses for illustration, measure on a device)." % (per_call_us, per_inst_us), 12, viz.GRAY, "ma")
viz.save(out2, os.path.join(viz.media_dir(__file__), "drawcalls-model.png"))
