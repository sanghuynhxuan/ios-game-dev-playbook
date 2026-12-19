"""Renders media/iframes-and-combo.png. The logic below mirrors Hurtable.swift."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "_common"))
from miniplot import Plot, COLORS
from PIL import Image

DT = 1 / 240
SCALE = [1.0, 1.0, 0.85, 0.7, 0.55, 0.4, 0.3]

def player_panel():
    hits = [0.2, 0.6, 1.0, 1.3, 1.5, 2.4]
    pl = Plot(780, 300, (0, 3.0), (0, 3.2), "Player: 1.0 s of i-frames after each hit, flicker at 10 Hz", "time (s)", "",
              margins=(120, 20, 44, 46), yticks=[])
    hp, iframes, t, hit_i = 100.0, 0.0, 0.0, 0
    hp_pts, vis, results = [], [], []
    while t <= 3.0:
        while hit_i < len(hits) and hits[hit_i] <= t + 1e-9:
            ok = iframes <= 0
            if ok:
                hp -= 10; iframes = 1.0
            results.append((hits[hit_i], ok))
            hit_i += 1
        vis.append((t, iframes <= 0 or int(iframes * 10 * 2) % 2 == 0))
        hp_pts.append((t, 1.1 + (hp - 60) / 40 * 1.0))
        iframes = max(0.0, iframes - DT); t += DT
    for ht, ok in results:
        if ok: pl.region(ht, min(ht + 1.0, 3.0), (252, 236, 205))
    pl.text(-0.05, 0.4, "sprite visible", anchor="rm")
    for t0, v in vis[::2]:
        if v: pl.rect(t0, 0.2, t0 + DT * 2, 0.6, fill=COLORS[0])
    pl.text(-0.05, 1.6, "HP", anchor="rm")
    pl.text(-0.05, 2.1, "100", anchor="rm", color=(90, 90, 90)); pl.text(-0.05, 1.1, "60", anchor="rm", color=(90, 90, 90))
    pl.line(hp_pts[::4], COLORS[3], 2.5)
    pl.text(-0.05, 2.9, "incoming hits", anchor="rm")
    for ht, ok in results:
        c = COLORS[2] if ok else COLORS[1]
        pl.dashed((ht, 0.0), (ht, 2.7), c, 1.5)
        pl.text(ht, 3.15, "lands" if ok else "ignored", color=c, anchor="ma")
    return pl.image()

def enemy_panel():
    pl = Plot(780, 300, (0, 1.8), (0, 12), "Enemy: no i-frames, combo scaling (base damage 10, stun 0.5 s)", "time (s)", "damage dealt",
              yticks=[0, 2, 4, 6, 8, 10, 12])
    chain, stun, t, hit_t = 0, 0.0, 0.0, 0.0
    times = [0.1 + 0.15 * i for i in range(9)]
    stun_pts = []
    hi = 0
    while t <= 1.8:
        if stun <= 0: chain = 0
        while hi < len(times) and times[hi] <= t + 1e-9:
            dmg = 10 * SCALE[min(chain, len(SCALE) - 1)]
            s = 0.5 * max(0.4, 1 - 0.12 * chain)
            stun = max(stun, s); chain += 1
            pl.rect(times[hi] - 0.045, 0, times[hi] + 0.045, dmg, fill=COLORS[1], outline=(120, 30, 30))
            pl.text(times[hi], dmg + 0.15, "%g" % round(dmg, 2), anchor="mb")
            hi += 1
        stun_pts.append((t, stun * 12 / 0.5 * 0.45))
        stun = max(0, stun - DT); t += DT
    pl.line(stun_pts[::4], COLORS[0], 2, label="stun left (scaled for plot)")
    pl.legend("tr")
    return pl.image()

a, b = player_panel(), enemy_panel()
out = Image.new("RGB", (780, 600), "white")
out.paste(a, (0, 0)); out.paste(b, (0, 300))
out.save(os.path.join(os.path.dirname(__file__), "media", "iframes-and-combo.png"), optimize=True)
