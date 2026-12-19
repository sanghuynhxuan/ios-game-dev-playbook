"""Procedural retro sound effects with numpy only (plus the stdlib wave module). Deterministic: every sound takes a seed."""
import wave
import numpy as np

SR = 22050


def t_axis(seconds):
    return np.arange(int(SR * seconds)) / SR


def adsr(n, a, d, s, r):
    """Envelope with attack/decay times as fractions of n, sustain level s, release fraction r."""
    na, nd, nr = int(n * a), int(n * d), int(n * r)
    ns = max(0, n - na - nd - nr)
    return np.concatenate([np.linspace(0, 1, na, endpoint=False), np.linspace(1, s, nd, endpoint=False),
                           np.full(ns, s), np.linspace(s, 0, nr)])[:n]


def osc(kind, freq, duty=0.5):
    """freq is a per-sample array in Hz (that is how sweeps work). Phase accumulates so sweeps are click free."""
    freq = np.asarray(freq, float)
    phase = np.cumsum(freq) / SR % 1.0
    if kind == "square": return np.where(phase < duty, 1.0, -1.0)
    if kind == "saw": return 2 * phase - 1
    if kind == "tri": return 4 * np.abs(phase - 0.5) - 1
    return np.sin(2 * np.pi * phase)


def sweep(f0, f1, n, curve="exp"):
    if curve == "exp": return f0 * (f1 / f0) ** np.linspace(0, 1, n)
    return np.linspace(f0, f1, n)


def lowpass(x, cutoff):
    """One pole low pass. cutoff in Hz, scalar or per-sample array."""
    c = np.broadcast_to(np.asarray(cutoff, float), x.shape)
    a = 1 - np.exp(-2 * np.pi * c / SR)
    y = np.zeros_like(x); s = 0.0
    for i in range(len(x)):
        s += a[i] * (x[i] - s); y[i] = s
    return y


def bitcrush(x, bits=6, hold=1):
    levels = 2 ** (bits - 1)
    y = np.round(x * (levels - 1)) / (levels - 1)
    if hold > 1: y = np.repeat(y[::hold], hold)[:len(x)]
    return y


def normalize(x, peak=0.8):
    x = x - np.mean(x)          # remove DC offset (asymmetric square waves have one)
    m = np.max(np.abs(x))
    return x * (peak / m) if m > 0 else x


# ---- the five sounds -------------------------------------------------------

def jump(seed=0):
    n = int(SR * 0.28)
    x = osc("square", sweep(220, 700, n), duty=0.35) * adsr(n, 0.02, 0.1, 0.6, 0.4)
    return normalize(x)


def coin(seed=0):
    n1, n2 = int(SR * 0.07), int(SR * 0.28)
    a = osc("square", np.full(n1, 988.0), 0.5) * adsr(n1, 0.02, 0.1, 0.9, 0.2)
    b = osc("square", np.full(n2, 1319.0), 0.5) * adsr(n2, 0.01, 0.3, 0.5, 0.5)
    return normalize(np.concatenate([a, b]))


def hit(seed=0):
    rng = np.random.default_rng(seed); n = int(SR * 0.16)
    noise = lowpass(rng.uniform(-1, 1, n), sweep(6000, 600, n)) * adsr(n, 0.005, 0.5, 0.1, 0.3)
    thump = osc("sine", sweep(180, 50, n)) * adsr(n, 0.005, 0.6, 0.0, 0.2)
    return normalize(0.7 * noise + 0.9 * thump)


def laser(seed=0):
    n = int(SR * 0.3); t = np.arange(n) / SR
    f = sweep(1900, 160, n) * (1 + 0.03 * np.sin(2 * np.pi * 38 * t))
    return normalize(osc("saw", f) * adsr(n, 0.01, 0.2, 0.5, 0.3))


def explosion(seed=0):
    rng = np.random.default_rng(seed); n = int(SR * 0.9)
    body = lowpass(rng.uniform(-1, 1, n), sweep(3500, 90, n)) * np.exp(-3.5 * np.arange(n) / n)
    rumble = osc("sine", sweep(70, 35, n)) * np.exp(-2.5 * np.arange(n) / n)
    return normalize(bitcrush(0.9 * body + 0.6 * rumble, bits=7, hold=2))


SOUNDS = {"jump": jump, "coin": coin, "hit": hit, "laser": laser, "explosion": explosion}


def write_wav(path, x):
    pcm = (np.clip(x, -1, 1) * 32767).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes(pcm.tobytes())


def read_wav(path):
    with wave.open(path, "rb") as w:
        assert w.getnchannels() == 1 and w.getsampwidth() == 2
        return np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").astype(float) / 32767, w.getframerate()
