"""Run: python3 test_synth.py     (stdlib + numpy). Prints 'all checks PASS' or exits non-zero."""
import os, sys, tempfile, wave
import numpy as np
import synth

fails = 0; n = 0
def check(ok, name):
    global fails, n
    n += 1
    print(("ok   " if ok else "FAIL ") + name)
    if not ok: fails += 1

def zcr(x): return np.mean(np.abs(np.diff(np.sign(x))) > 0)

expected = {"jump": 0.28, "coin": 0.35, "hit": 0.16, "laser": 0.30, "explosion": 0.90}
tmp = tempfile.mkdtemp()
for name, fn in synth.SOUNDS.items():
    x = fn(seed=1)
    check(abs(len(x) / synth.SR - expected[name]) < 0.01, f"{name}: length {len(x) / synth.SR:.2f}s matches design")
    check(0.5 < np.max(np.abs(x)) <= 0.81, f"{name}: peak {np.max(np.abs(x)):.2f} is loud but below clipping")
    check(abs(np.mean(x)) < 0.05 and np.sqrt(np.mean(x ** 2)) > 0.03, f"{name}: no big DC offset, not silent")
    check(np.all(np.isfinite(x)), f"{name}: no NaN or inf")
    p = os.path.join(tmp, name + ".wav"); synth.write_wav(p, x)
    y, sr = synth.read_wav(p)
    check(sr == synth.SR and os.path.getsize(p) < 300_000 and np.max(np.abs(y - x)) < 1 / 16000, f"{name}: WAV round trip ok, {os.path.getsize(p)} bytes")

check(all(np.array_equal(synth.SOUNDS[k](seed=3), synth.SOUNDS[k](seed=3)) for k in synth.SOUNDS), "same seed gives identical samples for all 5 sounds")
check(not np.array_equal(synth.hit(seed=1), synth.hit(seed=2)), "different seed changes the noise based sounds")
j = synth.jump(); h = len(j) // 2
check(zcr(j[h:]) > zcr(j[:h]) * 1.2, "jump: pitch rises (zero crossing rate up)")
l = synth.laser(); h = len(l) // 2
check(zcr(l[h:]) < zcr(l[:h]) * 0.7, "laser: pitch falls")
crushed = synth.bitcrush(np.linspace(-1, 1, 5000), bits=4)
check(len(np.unique(crushed)) <= 2 ** 4, f"bitcrush 4 bit leaves at most 16 levels ({len(np.unique(crushed))})")
if fails: print(f"{fails} FAILED"); sys.exit(1)
print(f"all checks PASS ({n})")
