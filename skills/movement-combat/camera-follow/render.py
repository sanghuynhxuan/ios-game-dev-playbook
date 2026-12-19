"""Renders media/camera-follow.gif: target path vs camera path with dead zone, look-ahead, bounds and a trauma shake.
The camera below mirrors Camera.swift (same constants as CameraConfig, level 48 wide instead of 80)."""
import math, os
from PIL import Image, ImageDraw, ImageFont

VIEW = (8.0, 4.5); DZ = (1.0, 0.7); FOLLOW = 6.0
LA_DIST, LA_REF, LA_RATE = 2.5, 6.0, 3.0
BMIN, BMAX = (0.0, 0.0), (48.0, 12.0)
MAXSHAKE, DECAY, FREQ = 0.8, 1.2, 16.0

def noise(x, seed):
    def h(n):
        v = (((n & 0xFFFFFFFF) * 374761393) + seed * 668265263) & 0xFFFFFFFF
        v = ((v ^ (v >> 13)) * 1274126177) & 0xFFFFFFFF
        v ^= v >> 16
        return v / 0xFFFFFFFF * 2 - 1
    i = math.floor(x); f = x - i; s = f * f * (3 - 2 * f)
    return h(i) * (1 - s) + h(i + 1) * s

def clampc(c):
    out = []
    for v, lo, hi, half in ((c[0], BMIN[0], BMAX[0], VIEW[0]), (c[1], BMIN[1], BMAX[1], VIEW[1])):
        out.append((lo + hi) / 2 if hi - lo <= 2 * half else min(max(v, lo + half), hi - half))
    return out

def target(t):
    """Returns (x, y, vx)."""
    segs = [(0.8, 0), (6.3, 7.0), (7.3, 0), (8.8, -6.0), (99, 7.0)]
    x, last, vx = 3.0, 0.0, 0.0
    for end, v in segs:
        dur = min(t, end) - last
        if dur > 0: x += v * dur
        if t <= end:
            vx = v; break
        last = end
    y = 1.5
    for j0 in (2.0, 4.0, 9.6):
        if j0 <= t <= j0 + 0.7: y += 3.5 * math.sin(math.pi * (t - j0) / 0.7)
    return x, y, vx

DT = 1 / 60
cam = [8.0, 4.5]; la = 0.0; trauma = 0.0; clock = 0.0
cam = clampc(cam)
frames_data = []
T_END = 10.5
for i in range(int(T_END / DT)):
    t = i * DT
    if abs(t - 6.8) < DT / 2: trauma = 1.0
    x, y, vx = target(t)
    la += (max(-1, min(1, vx / LA_REF)) * LA_DIST - la) * (1 - math.exp(-LA_RATE * DT))
    fx, fy = x + la, y
    gx, gy = cam
    if fx > cam[0] + DZ[0]: gx = fx - DZ[0]
    elif fx < cam[0] - DZ[0]: gx = fx + DZ[0]
    if fy > cam[1] + DZ[1]: gy = fy - DZ[1]
    elif fy < cam[1] - DZ[1]: gy = fy + DZ[1]
    k = 1 - math.exp(-FOLLOW * DT)
    cam = clampc([cam[0] + (gx - cam[0]) * k, cam[1] + (gy - cam[1]) * k])
    trauma = max(0.0, trauma - DECAY * DT); clock += DT
    s = trauma * trauma * MAXSHAKE
    rc = clampc([cam[0] + s * noise(clock * FREQ, 1), cam[1] + s * noise(clock * FREQ, 2)])
    frames_data.append(dict(t=t, tx=x, ty=y, cx=cam[0], cy=cam[1], rx=rc[0], ry=rc[1], la=la, trauma=trauma))

S, W, H = 2, 760, 340
PX = 15.0; OX, OY = 20, 36
try:
    F = ImageFont.load_default(size=13 * S); FB = ImageFont.load_default(size=16 * S)
except TypeError:
    F = FB = ImageFont.load_default()

def wx(x): return (OX + x * PX) * S
def wy(y): return (OY + (12 - y) * PX) * S

# static time plot geometry
PL, PR, PT, PB = 60, 740, 250, 318
def px(t): return (PL + t / T_END * (PR - PL)) * S
def py(x): return (PB - x / 48 * (PB - PT)) * S

frames = []
for n in range(0, len(frames_data), 5):
    f = frames_data[n]
    im = Image.new("RGB", (W * S, H * S), "white"); d = ImageDraw.Draw(im)
    d.text((OX * S, 10 * S), "Camera follow: dead zone, look-ahead, smoothing, level bounds, trauma shake", font=FB, fill=(20, 20, 20))
    d.rectangle([(wx(0), wy(12)), (wx(48), wy(0))], fill=(238, 244, 238), outline=(60, 60, 60), width=2 * S)
    d.rectangle([(wx(0), wy(1.0)), (wx(48), wy(0))], fill=(200, 190, 170))
    # trails
    for m in range(max(0, n - 120), n, 6):
        g = frames_data[m]
        d.ellipse([(wx(g["tx"]) - 2 * S, wy(g["ty"]) - 2 * S), (wx(g["tx"]) + 2 * S, wy(g["ty"]) + 2 * S)], fill=(150, 190, 235))
        d.ellipse([(wx(g["cx"]) - 2 * S, wy(g["cy"]) - 2 * S), (wx(g["cx"]) + 2 * S, wy(g["cy"]) + 2 * S)], fill=(245, 190, 120))
    # camera view (shaken) and dead zone
    d.rectangle([(wx(f["rx"] - VIEW[0]), wy(f["ry"] + VIEW[1])), (wx(f["rx"] + VIEW[0]), wy(f["ry"] - VIEW[1]))], outline=(230, 120, 10), width=3 * S)
    d.rectangle([(wx(f["cx"] - DZ[0]), wy(f["cy"] + DZ[1])), (wx(f["cx"] + DZ[0]), wy(f["cy"] - DZ[1]))], outline=(120, 120, 120), width=S)
    # look-ahead focus
    fx = f["tx"] + f["la"]
    d.line([(wx(f["tx"]), wy(f["ty"])), (wx(fx), wy(f["ty"]))], fill=(40, 150, 60), width=2 * S)
    d.ellipse([(wx(fx) - 3 * S, wy(f["ty"]) - 3 * S), (wx(fx) + 3 * S, wy(f["ty"]) + 3 * S)], fill=(40, 150, 60))
    # target
    d.ellipse([(wx(f["tx"]) - 6 * S, wy(f["ty"]) - 6 * S), (wx(f["tx"]) + 6 * S, wy(f["ty"]) + 6 * S)], fill=(31, 119, 180), outline=(10, 50, 90), width=S)
    # legend line
    d.text((OX * S, (OY + 12 * PX + 8) * S), "blue: target   green: look-ahead focus   gray box: dead zone   orange box: camera view   trauma %.2f" % f["trauma"], font=F, fill=(40, 40, 40))
    # time plot
    d.rectangle([(PL * S, PT * S), (PR * S, PB * S)], outline=(60, 60, 60), width=S)
    d.text(((PL - 6) * S, PT * S), "x 48", font=F, fill=(90, 90, 90), anchor="rm")
    d.text(((PL - 6) * S, PB * S), "0", font=F, fill=(90, 90, 90), anchor="rm")
    d.text(((PL + PR) / 2 * S, (PB + 4) * S), "time 0 to 10.5 s.  target x (blue), camera x (orange); flat orange = level bounds", font=F, fill=(60, 60, 60), anchor="ma")
    d.line([(px(g["t"]), py(g["tx"])) for g in frames_data[:n + 1:6]] or [(px(0), py(3)), (px(0), py(3))], fill=(31, 119, 180), width=2 * S)
    d.line([(px(g["t"]), py(g["cx"])) for g in frames_data[:n + 1:6]] or [(px(0), py(8)), (px(0), py(8))], fill=(230, 120, 10), width=2 * S)
    d.line([(px(f["t"]), PT * S), (px(f["t"]), PB * S)], fill=(160, 160, 160), width=S)
    frames.append(im.resize((W, H), Image.LANCZOS))

KEY = [(31, 119, 180), (10, 50, 90), (230, 120, 10), (40, 150, 60), (150, 190, 235), (245, 190, 120), (238, 244, 238),
       (200, 190, 170), (60, 60, 60), (120, 120, 120), (160, 160, 160)]
colors = list(KEY)
for c in KEY[:6]:
    for a_ in (0.25, 0.5, 0.75):
        colors.append(tuple(int(c[i] * (1 - a_) + 255 * a_) for i in range(3)))
colors += [(v, v, v) for v in range(0, 256, 16)]
pal = Image.new("P", (1, 1))
flat = [x for c in colors for x in c]
pal.putpalette(flat + [0] * (768 - len(flat)))
frames = [fr.quantize(palette=pal, dither=Image.Dither.NONE) for fr in frames]
frames[0].save(os.path.join(os.path.dirname(__file__), "media", "camera-follow.gif"), save_all=True,
               append_images=frames[1:], duration=83, loop=0, optimize=True, disposal=1)
