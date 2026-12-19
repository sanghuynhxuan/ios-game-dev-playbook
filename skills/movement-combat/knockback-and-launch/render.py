"""Renders media/knockback-trajectories.png: launches at 0, 50, 100 and 150 percent damage into a box.
Dots are drawn every 1/30 s so spacing shows speed; the cluster at the start is hit-stop. Mirrors Knockback.swift."""
import math, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "_common"))
from miniplot import Plot, COLORS

P = dict(base=6.0, growth=0.05, drag=3.0, stop=0.5, e=0.7, minb=4.0, maxb=2, hs=0.08, bhs=0.05)
LO, HI = (0.0, 0.0), (2.5, 1.4)

def launch(damage, angle_deg, start=(0.5, 0.5), dt=1 / 240):
    sp = P["base"] + P["growth"] * damage
    d = (math.cos(math.radians(angle_deg)), math.sin(math.radians(angle_deg)))
    pos, vel, pend, state, hsl, bounces = list(start), [0, 0], [d[0] * sp, d[1] * sp], "hs", P["hs"], 0
    pts, t, bounce_pts = [], 0.0, []
    while t < 6:
        pts.append((t, pos[0], pos[1], state))
        t += dt
        if state == "hs":
            hsl -= dt
            if hsl <= 0: vel = pend[:]; state = "fly"
            continue
        f = math.exp(-P["drag"] * dt); vel = [vel[0] * f, vel[1] * f]
        pos[0] += vel[0] * dt; pos[1] += vel[1] * dt
        bounced = False
        for a in (0, 1):
            hitw = False
            if pos[a] < LO[a]: pos[a] = LO[a]; hitw = vel[a] < 0
            elif pos[a] > HI[a]: pos[a] = HI[a]; hitw = vel[a] > 0
            if hitw:
                if abs(vel[a]) >= P["minb"] and bounces < P["maxb"]: vel[a] = -vel[a] * P["e"]; bounced = True
                else: vel[a] = 0
        if bounced:
            bounces += 1; bounce_pts.append(tuple(pos)); pend = vel[:]; vel = [0, 0]; hsl = P["bhs"]; state = "hs"
        if state == "fly" and math.hypot(*vel) < P["stop"]: break
    return pts, bounce_pts

pl = Plot(780, 490, (0, 2.5), (0, 1.4), "Launch at 15 degrees toward a wall 2 units away (dots every 1/30 s)", "x", "y",
          xticks=[0, 0.5, 1, 1.5, 2, 2.5], yticks=[0, 0.5, 1], margins=(50, 20, 44, 52))
for i, dmg in enumerate([0, 50, 100, 150]):
    pts, bps = launch(dmg, 15)       # same angle, different damage
    pl.line([(x, y) for _, x, y, _ in pts], COLORS[i], 1.5, label="%d%% damage (launch speed %.1f)" % (dmg, P["base"] + P["growth"] * dmg))
    last = -1
    for t, x, y, st in pts:
        if int(t * 30) != last:
            last = int(t * 30); pl.dot(x, y, COLORS[i], 3)
    for bx, by in bps: pl.dot(bx, by, (0, 0, 0), 5)
    ex, ey = pts[-1][1], pts[-1][2]
    pl.text(ex, ey, "stop", anchor="lb", dx=4, dy=-4, color=COLORS[i])
pl.dot(0.5, 0.5, (0, 0, 0), 6); pl.text(0.5, 0.5, "hit here, frozen 0.08 s", anchor="lm", dx=10, dy=18)
pl.text(2.48, 0.03, "black dots: wall bounces (extra 0.05 s freeze)", anchor="rb")
pl.legend("tl")
pl.save(os.path.join(os.path.dirname(__file__), "media", "knockback-trajectories.png"))
