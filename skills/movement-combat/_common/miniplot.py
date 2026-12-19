"""Tiny Pillow-only plotting helper shared by the render scripts in this folder.

Everything is drawn at 2x and downsampled for smooth lines. Coordinates passed to the
methods are data coordinates unless a method says "px".
"""
import math
from PIL import Image, ImageDraw, ImageFont

COLORS = [(31, 119, 180), (214, 39, 40), (44, 160, 44), (230, 120, 10),
          (148, 103, 189), (23, 170, 190), (110, 110, 110)]
LIGHT = [(214, 232, 247), (250, 220, 220), (221, 241, 221), (253, 235, 210),
         (232, 222, 244), (210, 238, 242), (232, 232, 232)]


def font(size):
    try:
        return ImageFont.load_default(size=size)
    except TypeError:  # very old Pillow
        return ImageFont.load_default()


def nice_ticks(lo, hi, n=6):
    span = hi - lo
    raw = span / n
    mag = 10 ** math.floor(math.log10(raw))
    step = mag
    for m in (1, 2, 2.5, 5, 10):
        if raw <= m * mag:
            step = m * mag
            break
    first = math.ceil(lo / step - 1e-9) * step
    out = []
    v = first
    while v <= hi + 1e-9:
        out.append(round(v, 10))
        v += step
    return out


def fmt(v):
    return ("%g" % round(v, 6))


class Plot:
    def __init__(self, w, h, xr, yr, title="", xlabel="", ylabel="",
                 margins=(70, 20, 44, 52), xticks=None, yticks=None, S=2):
        self.w, self.h, self.S = w, h, S
        self.xr, self.yr = xr, yr
        self.l, self.r, self.t, self.b = margins
        self.img = Image.new("RGB", (w * S, h * S), "white")
        self.d = ImageDraw.Draw(self.img)
        self.f = font(13 * S)
        self.fb = font(17 * S)
        self.legend_items = []
        self.xticks = xticks if xticks is not None else nice_ticks(*xr)
        self.yticks = yticks if yticks is not None else nice_ticks(*yr)
        self.title, self.xlabel, self.ylabel = title, xlabel, ylabel
        self._frame()

    # data -> hi-res pixel
    def X(self, x):
        return (self.l + (x - self.xr[0]) / (self.xr[1] - self.xr[0]) * (self.w - self.l - self.r)) * self.S

    def Y(self, y):
        return (self.h - self.b - (y - self.yr[0]) / (self.yr[1] - self.yr[0]) * (self.h - self.t - self.b)) * self.S

    def _frame(self):
        d, S = self.d, self.S
        for v in self.xticks:
            d.line([(self.X(v), self.Y(self.yr[0])), (self.X(v), self.Y(self.yr[1]))], fill=(228, 228, 228), width=S)
            d.text((self.X(v), self.Y(self.yr[0]) + 6 * S), fmt(v), font=self.f, fill=(70, 70, 70), anchor="ma")
        for v in self.yticks:
            d.line([(self.X(self.xr[0]), self.Y(v)), (self.X(self.xr[1]), self.Y(v))], fill=(228, 228, 228), width=S)
            d.text((self.X(self.xr[0]) - 6 * S, self.Y(v)), fmt(v), font=self.f, fill=(70, 70, 70), anchor="rm")
        box = [(self.X(self.xr[0]), self.Y(self.yr[1])), (self.X(self.xr[1]), self.Y(self.yr[0]))]
        d.rectangle(box, outline=(60, 60, 60), width=S)
        if self.title:
            d.text((self.l * S, 10 * S), self.title, font=self.fb, fill=(20, 20, 20), anchor="la")
        if self.xlabel:
            d.text(((self.l + (self.w - self.l - self.r) / 2) * S, (self.h - 8) * S), self.xlabel,
                   font=self.f, fill=(40, 40, 40), anchor="ms")
        if self.ylabel:
            tmp = Image.new("RGBA", (300 * S, 24 * S), (255, 255, 255, 0))
            ImageDraw.Draw(tmp).text((150 * S, 12 * S), self.ylabel, font=self.f, fill=(40, 40, 40), anchor="mm")
            tmp = tmp.rotate(90, expand=True)
            cy = (self.t + (self.h - self.t - self.b) / 2) * S
            self.img.paste(tmp, (int(14 * S - tmp.width / 2), int(cy - tmp.height / 2)), tmp)

    # drawing -----------------------------------------------------------
    def region(self, x0, x1, color=(235, 235, 245), y0=None, y1=None):
        y0 = self.yr[0] if y0 is None else y0
        y1 = self.yr[1] if y1 is None else y1
        self.d.rectangle([(self.X(x0), self.Y(y1)), (self.X(x1), self.Y(y0))], fill=color)

    def line(self, pts, color=COLORS[0], width=2.5, label=None):
        self.d.line([(self.X(x), self.Y(y)) for x, y in pts], fill=color, width=int(width * self.S), joint="curve")
        if label:
            self.legend_items.append((label, color))

    def dashed(self, p0, p1, color=(90, 90, 90), width=1.5, dash=6):
        x0, y0, x1, y1 = self.X(p0[0]), self.Y(p0[1]), self.X(p1[0]), self.Y(p1[1])
        L = math.hypot(x1 - x0, y1 - y0)
        n = max(1, int(L / (dash * self.S * 2)))
        for i in range(n):
            a, b = (2 * i) / (2 * n), (2 * i + 1) / (2 * n)
            self.d.line([(x0 + (x1 - x0) * a, y0 + (y1 - y0) * a), (x0 + (x1 - x0) * b, y0 + (y1 - y0) * b)],
                        fill=color, width=int(width * self.S))

    def dot(self, x, y, color=COLORS[1], r=4):
        X, Y, R = self.X(x), self.Y(y), r * self.S
        self.d.ellipse([(X - R, Y - R), (X + R, Y + R)], fill=color)

    def text(self, x, y, s, color=(30, 30, 30), anchor="la", big=False, dx=0, dy=0):
        self.d.text((self.X(x) + dx * self.S, self.Y(y) + dy * self.S), s, font=self.fb if big else self.f,
                    fill=color, anchor=anchor)

    def rect(self, x0, y0, x1, y1, fill=None, outline=None, width=1):
        self.d.rectangle([(self.X(x0), self.Y(y1)), (self.X(x1), self.Y(y0))], fill=fill, outline=outline,
                         width=int(width * self.S))

    def legend(self, loc="tr"):
        if not self.legend_items:
            return
        pad, lh = 8 * self.S, 20 * self.S
        wmax = max(self.d.textlength(s, font=self.f) for s, _ in self.legend_items) + 36 * self.S
        hh = lh * len(self.legend_items) + pad
        x1 = self.X(self.xr[1]) - 8 * self.S if "r" in loc else self.X(self.xr[0]) + 8 * self.S + wmax
        y0 = self.Y(self.yr[1]) + 8 * self.S if "t" in loc else self.Y(self.yr[0]) - 8 * self.S - hh
        x0 = x1 - wmax
        self.d.rectangle([(x0, y0), (x1, y0 + hh)], fill=(255, 255, 255), outline=(170, 170, 170), width=self.S)
        for i, (s, c) in enumerate(self.legend_items):
            yy = y0 + pad / 2 + lh * i + lh / 2
            self.d.line([(x0 + 6 * self.S, yy), (x0 + 26 * self.S, yy)], fill=c, width=3 * self.S)
            self.d.text((x0 + 32 * self.S, yy), s, font=self.f, fill=(30, 30, 30), anchor="lm")

    def image(self):
        return self.img.resize((self.w, self.h), Image.LANCZOS)

    def save(self, path):
        self.image().save(path, optimize=True)
