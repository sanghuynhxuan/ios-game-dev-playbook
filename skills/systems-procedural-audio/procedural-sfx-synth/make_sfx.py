"""usage: python3 make_sfx.py <out_dir>   writes 5 WAVs and a spectrogram PNG"""
import sys, os
import numpy as np
from PIL import Image, ImageDraw
import synth

out = sys.argv[1]; os.makedirs(out, exist_ok=True)

def spectrogram(x, n=512, hop=128):
    w = np.hanning(n); frames = [np.abs(np.fft.rfft(x[i:i + n] * w)) for i in range(0, max(1, len(x) - n), hop)]
    s = 20 * np.log10(np.array(frames).T + 1e-6)
    return np.clip((s - (s.max() - 70)) / 70, 0, 1)

def color(v):  # dark blue -> purple -> orange -> yellow
    stops = np.array([[10, 10, 40], [90, 30, 130], [230, 100, 50], [255, 240, 140]], float)
    p = v * 3; i = np.minimum(p.astype(int), 2); f = (p - i)[..., None]
    return (stops[i] * (1 - f) + stops[i + 1] * f).astype(np.uint8)

PW, PH = 260, 150
img = Image.new("RGB", (5 * (PW + 16) + 16, PH + 120), "white"); g = ImageDraw.Draw(img)
for k, (name, fn) in enumerate(synth.SOUNDS.items()):
    x = fn(seed=1); path = os.path.join(out, f"{name}.wav"); synth.write_wav(path, x)
    x0 = 16 + k * (PW + 16)
    g.text((x0, 6), f"{name} ({len(x) / synth.SR:.2f} s)", fill="black")
    sp = spectrogram(x)[:200][::-1]                       # 0 to ~4.3 kHz, low frequencies at the bottom
    im = Image.fromarray(color(sp)).resize((PW, PH), Image.BILINEAR); img.paste(im, (x0, 24))
    g.text((x0, 24 + PH + 2), "x: time   y: 0 to 4.3 kHz", fill=(80, 80, 80))
    wy = 24 + PH + 52; g.rectangle([x0, wy - 30, x0 + PW, wy + 30], outline=(180, 180, 180))
    m = max(1, len(x) // PW); pts = [(x0 + i, wy - 28 * float(x[i * m:(i + 1) * m][np.argmax(np.abs(x[i * m:(i + 1) * m]))])) for i in range(PW) if (i + 1) * m <= len(x)]
    g.line(pts, fill=(30, 90, 190)); g.text((x0, wy + 32), "waveform (peak per column)", fill=(80, 80, 80))
img.quantize(colors=64).save(os.path.join(out, "sfx-spectrograms.png"), optimize=True)
