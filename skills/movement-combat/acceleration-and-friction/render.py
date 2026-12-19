"""Renders media/accel-ice-air.png: speed over time on grip, ice and in the air.
The step function below mirrors stepVelocity() in Movement.swift."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "_common"))
from miniplot import Plot, COLORS

P = dict(maxSpeed=6.0, accel=40.0, decel=50.0, turnAccel=90.0, airAccel=0.6, airDecel=0.15)

def step(v, inp, grounded, grip, dt):
    target = inp * P["maxSpeed"]
    if inp == 0:
        rate = P["decel"] * (grip if grounded else P["airDecel"])
    elif v != 0 and (v < 0) != (inp < 0):
        rate = P["turnAccel"] * (grip if grounded else P["airAccel"])
    elif abs(target) < abs(v):
        rate = P["decel"] * (grip if grounded else P["airDecel"])
    else:
        rate = P["accel"] * (grip if grounded else P["airAccel"])
    d = rate * dt
    return target if abs(target - v) <= d else v + (d if target > v else -d)

def run(grounded, grip):
    dt, v, out = 1 / 240, 0.0, []
    for i in range(int(4.0 / dt) + 1):
        t = i * dt
        inp = 1 if t < 1.0 else (0 if t < 2.0 else -1) if t < 3.2 else 0
        v = step(v, inp, grounded, grip, dt)
        out.append((t, v))
    return out

pl = Plot(760, 420, (0, 4), (-7, 7), "Speed over time: hold right 0-1 s, release, hold left 2-3.2 s, release",
          "time (s)", "velocity (units/s)", yticks=[-6, -3, 0, 3, 6])
pl.region(0, 1, (232, 242, 252)); pl.region(2, 3.2, (252, 236, 232))
pl.line(run(True, 1.0), COLORS[0], label="ground, grip 1.0")
pl.line(run(True, 0.1), COLORS[1], label="ice, grip 0.1")
pl.line(run(False, 1.0), COLORS[2], label="air")
pl.text(0.5, -6.4, "right held", anchor="ma"); pl.text(2.6, -6.4, "left held", anchor="ma")
pl.legend("tr")
pl.save(os.path.join(os.path.dirname(__file__), "media", "accel-ice-air.png"))
