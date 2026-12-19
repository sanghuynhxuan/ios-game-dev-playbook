# procedural-sfx-synth

## What it is

Five retro game sound effects (jump, coin, hit, laser, explosion) made from math: oscillators, sweeps, envelopes, noise, a one pole low pass and a bit crusher. Python 3 with numpy only, writes 16 bit mono WAV files. Every sound takes a seed, so output is byte for byte reproducible.

![spectrograms](media/sfx-spectrograms.png)

Audio files (22.05 kHz mono, 7 to 40 KB each): [jump](media/jump.wav), [coin](media/coin.wav), [hit](media/hit.wav), [laser](media/laser.wav), [explosion](media/explosion.wav).

## When to use / when not

Use for prototypes and jam games, for placeholder audio that is already in tune with the game, for pixel art styles, and for tiny app size (generate at build time or ship the small WAVs). Also a good way to learn what a "sweep" or "envelope" does.

Not for realistic sound (footsteps, voices, cloth): record or license those. Not a replacement for a sound designer on a shipped title, but a fine base to layer.

## How it works

| Building block | What it does |
|---|---|
| Oscillator | Phase accumulates `cumsum(freq)/sr`, so a per sample frequency array is a click free sweep. Square (duty), saw, triangle, sine |
| Sweep | `f0 * (f1/f0)^t` is exponential (equal musical steps per second, sounds natural). Linear sounds mechanical |
| ADSR envelope | Attack, decay, sustain level, release as fractions of the length. Without an envelope every sound clicks |
| Noise | `numpy.random.default_rng(seed)`, uniform |
| Low pass | One pole filter, cutoff can sweep per sample (bright to dull = the "boom" of an explosion) |
| Bit crush | Quantize to N bits and hold samples, gives the gritty console feel |

Recipes (all numbers are starting guesses, tweak by ear):

| Sound | Recipe |
|---|---|
| jump | Square duty 0.35, sweep 220 to 700 Hz in 0.28 s, quick attack, long release |
| coin | Two square notes, B5 (988 Hz) for 70 ms then E6 (1319 Hz) for 280 ms, the rising fourth reads as "reward" |
| hit | Noise through a low pass sweeping 6000 to 600 Hz, plus a sine thump falling 180 to 50 Hz, 160 ms |
| laser | Saw sweep 1900 to 160 Hz with 3 percent vibrato at 38 Hz, 0.3 s |
| explosion | Noise low passed 3500 to 90 Hz with exponential decay, plus a 70 to 35 Hz sine rumble, then 7 bit crush with 2 sample hold, 0.9 s |

Every sound ends in `normalize`, which removes the DC offset (asymmetric square waves have one) and scales to a peak of 0.8, leaving headroom before the game mixer.

## Code walk-through

```python
def osc(kind, freq, duty=0.5):
    phase = np.cumsum(np.asarray(freq, float)) / SR % 1.0      # freq per sample => sweeps
    if kind == "square": return np.where(phase < duty, 1.0, -1.0)
    if kind == "saw":    return 2 * phase - 1
    ...
def laser(seed=0):
    n = int(SR * 0.3); t = np.arange(n) / SR
    f = sweep(1900, 160, n) * (1 + 0.03 * np.sin(2 * np.pi * 38 * t))
    return normalize(osc("saw", f) * adsr(n, 0.01, 0.2, 0.5, 0.3))
```

Spectrogram reading guide: the jump is a rising set of harmonics (square waves have odd harmonics), the coin is two horizontal lines (two steady notes), the laser falls, the hit and explosion are broadband noise that darkens from left to right as the filter closes.

## Pitfalls

1. **Square and saw aliasing.** Naive waveforms fold harmonics above Nyquist back as harsh noise at high pitches. Fine for a chip tune look; for clean tones use a band limited oscillator or oversample.
2. **No envelope, clicks.** A sudden start or stop is a step in the waveform. Always fade in a few ms and out.
3. **DC offset.** A duty cycle other than 0.5 shifts the mean. It wastes headroom and thumps on start. Remove the mean.
4. **Clipping in the engine.** Peaks at 1.0 plus several simultaneous sounds clip at the mixer. Keep 0.8 or lower (see `audio-mixer-and-ducking`).
5. **Same sample every time.** A hit sound repeated 10 times per second sounds mechanical. Generate 4 seeded variants and a small random pitch shift.
6. **Python filter loop speed.** The one pole loop is fine for under a second of audio. For long sounds vectorize or use scipy offline, not at runtime.
7. **Float to int conversion.** Clip before `astype(int16)` or wrap around creates loud pops.

## How we test it

`test_synth.py` runs 30 checks with no audio hardware: for each sound its duration matches the design, peak is between 0.5 and 0.81, no large DC, not silent, all values finite, WAV round trip (sample rate, quantization error under one 16 bit step, file under 300 KB); all sounds deterministic for a seed; a different seed changes noise sounds; the jump rises and the laser falls (zero crossing rate in the second half vs the first); bit crush leaves at most 2^bits levels.

```
python3 test_synth.py                 # prints all checks PASS
python3 make_sfx.py media             # rewrites WAVs and the spectrogram (needs Pillow)
```

## Try this

1. Make a power up: a triangle arpeggio C5, E5, G5, C6 at 60 ms each. Add a test that asserts four distinct pitches by zero crossings per quarter.
2. Add a `pitch` parameter to `hit` and render three variants of seeds 1 to 3 with pitch 0.9, 1.0, 1.1. Listen: is it better than one sample?
3. Crush the coin to 4 bits with hold 4 and compare its spectrogram with the clean one. Where does the extra energy appear?
