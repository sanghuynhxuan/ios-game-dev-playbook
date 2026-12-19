#!/usr/bin/env python3
"""Make a music file loop cleanly and sit at one loudness. Needs ffmpeg + numpy.

  python3 loudnorm_loop.py in.mp3 out.wav [--demo]

1) find the pair of points (start inside the first 40 %, end inside the last 40 %) whose short
   audio windows are the most similar, 2) cut between them, 3) crossfade the seam 1.5 s,
4) loudnorm to -18 LUFS / -1.5 dBTP (handheld target; use -24 for TV games). AI music usually has an intro and a fade-out even when you
ask for none, so cutting a loop is mandatory, not optional."""
import subprocess, sys, tempfile, numpy as np, wave, pathlib

SR = 22050
def decode(path):
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", str(SR), "-f", "s16le", "-"],
                         check=True, capture_output=True).stdout
    return np.frombuffer(raw, np.int16).astype(np.float32) / 32768

def best_loop(x, win=SR // 2, step=SR // 10):
    n = len(x); a_pts = range(int(n * .05), int(n * .40), step); b_pts = range(int(n * .60), n - win, step)
    def feat(i):
        seg = x[i:i + win] * np.hanning(win); sp = np.abs(np.fft.rfft(seg))[:200]
        return sp / (np.linalg.norm(sp) + 1e-9)
    fa = {i: feat(i) for i in a_pts}; fb = {j: feat(j) for j in b_pts}
    return max(((float(fa[i] @ fb[j]), i, j) for i in fa for j in fb))

def seam_flux(x, at, w=SR // 4):
    """Spectral change across the seam, as a ratio of the body average: ~1.0 means invisible."""
    def sp(s): return np.abs(np.fft.rfft(s * np.hanning(len(s))))[:200]
    body = np.mean([np.abs(sp(x[i:i + w]) - sp(x[i + w:i + 2 * w])).sum() for i in range(0, len(x) - 2 * w, w * 4)])
    seam = np.abs(sp(x[at - w:at]) - sp(x[at:at + w])).sum()
    return float(seam / (body + 1e-9))

def main():
    src, dst = sys.argv[1], sys.argv[2]
    tmp = tempfile.mkdtemp()
    if "--demo" in sys.argv:   # 12 s synthetic pad with an intro ramp and a fade-out
        t = np.arange(SR * 12) / SR; x = (np.sin(2*np.pi*220*t) + .5*np.sin(2*np.pi*330*t)) * .3
        x *= np.minimum(1, t / 2) * np.minimum(1, (12 - t) / 2)
        src = f"{tmp}/demo.wav"
        with wave.open(src, "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes((x * 32767).astype(np.int16).tobytes())
    x = decode(src); score, i, j = best_loop(x)
    loop = x[i:j]; xf = int(1.5 * SR); xf = min(xf, len(loop) // 3)
    fade = np.linspace(0, 1, xf)
    body = np.concatenate([loop[xf:-xf], loop[-xf:] * (1 - fade) + loop[:xf] * fade])   # tail blends into head
    print(f"loop {i/SR:.2f}s..{j/SR:.2f}s  similarity {score:.3f}  seam/body flux {seam_flux(np.tile(body, 2), len(body)):.2f}")
    raw = f"{tmp}/loop.wav"
    with wave.open(raw, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes((body * 32767).astype(np.int16).tobytes())
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", raw, "-af", "loudnorm=I=-18:TP=-1.5:LRA=11", dst], check=True)
    print("wrote", dst)

if __name__ == "__main__": main()
