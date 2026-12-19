"""Renders media/jump-arcs.png: jump arcs for tap, short hold and full hold, plus a coyote jump off a ledge.
JumpState below mirrors Jump.swift."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "_common"))
from miniplot import Plot, COLORS

H, TA = 2.5, 0.4
G, V0 = 2 * H / TA ** 2, 2 * H / TA
REL, FALL, TERM, COY = 2.8, 1.5, 20.0, 0.1
DT = 1 / 60
VX = 6.0

def arc(hold_frames, ledge_frames=None):
    """Returns list of (x, y). ledge_frames: player walks off a ledge at x=0 and presses jump that many frames later."""
    pts, y, vy, x = [], 0.0, 0.0, 0.0
    coyote, jumped_once = 0.0, False
    if ledge_frames is None:
        press_f, ledge_f = 0, None
    else:
        press_f, ledge_f = ledge_frames, 0
    f = 0
    # start with the player on the ground (x = -1.5 for ledge case)
    if ledge_frames is not None:
        x = -VX * DT * 6
    grounded_prev = True
    while f < 200:
        on_ground = (y <= 0 and vy <= 0) and (ledge_frames is None or x < 0)
        coyote = COY if on_ground else max(0.0, coyote - DT)
        pressed = (f == press_f) if ledge_frames is None else (not on_ground and f == press_f + 6)
        if ledge_frames is not None:
            pressed = (f == 6 + ledge_frames)
        jumped = False
        if pressed and coyote > 0:
            vy, jumped, coyote = V0, True, 0.0
        if on_ground and not jumped:
            vy, dy = 0.0, 0.0
        else:
            held = f <= (press_f if ledge_frames is None else 6 + ledge_frames) + hold_frames
            mult = (REL if not held else 1.0) if vy > 0 else FALL
            g = G * mult
            dy = vy * DT - 0.5 * g * DT * DT
            vy = max(vy - g * DT, -TERM)
        y += dy
        if ledge_frames is None and y < 0: y, vy = 0.0, 0.0
        x += VX * DT * (1 if (ledge_frames is not None or f > 0) else 0)
        pts.append((x, y))
        f += 1
        if (ledge_frames is None and f > 3 and y == 0) or y < -4:
            break
    return pts

pl = Plot(780, 430, (-2, 8), (-2, 4.6), "Jump arcs (h = 2.5, time to apex = 0.4 s, run speed 6)", "x (units)", "height (units)",
          yticks=[-2, -1, 0, 1, 2, 3, 4])
pl.rect(-2, -2, 0, 0, fill=(205, 205, 205), outline=(120, 120, 120))
pl.line([(0, 0), (8, 0)], (150, 150, 150), 1.5)
for hold, col, name in [(100, COLORS[0], "full hold"), (8, COLORS[2], "held 8 frames"), (0, COLORS[1], "tap")]:
    pts = arc(hold)
    pl.line(pts, col, label=name)
    ax, ay = max(pts, key=lambda p: p[1])
    pl.dot(ax, ay, col, 4)
    pl.text(ax, ay + 0.08, "apex %.2f" % ay, anchor="mb", dx=0)
cy = arc(100, ledge_frames=5)
pl.line(cy, COLORS[3], width=2.5, label="coyote jump, 5 frames after ledge")
pl.text(-1, -0.2, "ledge", anchor="mm", color=(60, 60, 60))
pl.dashed((0, -2), (0, 4.6), (120, 120, 120), 1.2)
pl.legend("tr")
pl.save(os.path.join(os.path.dirname(__file__), "media", "jump-arcs.png"))
