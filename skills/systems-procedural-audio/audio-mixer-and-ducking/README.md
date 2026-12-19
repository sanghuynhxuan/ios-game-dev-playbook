# audio-mixer-and-ducking

## What it is

The gain math behind a game mixer: decibel conversions, a bus tree (master, music, sfx, voice) where gains add in dB, a **sidechain ducker** that lowers music while a voice line plays (attack, hold, release), and a **peak limiter** that guarantees the output never passes a ceiling. Pure Swift on plain `Double` samples, so it is testable without audio hardware, and it ports to `AVAudioEngine` taps or your own render callback.

![envelopes](media/mixer-ducking.png)

Left: music gain in dB drops 12 dB when the voice starts, holds, and recovers slowly. Middle: music peak before and after. Right: the limiter gain dips during a loud sfx burst and the output peak stays at the 0.89 ceiling.

## When to use / when not

Use for any game with music, effects and speech: ducking keeps dialogue and tutorial prompts intelligible, the limiter protects against clipping when 8 explosions overlap.

Not a mastering chain. For a polished limiter add lookahead (delay the signal a few ms so gain can start falling before the peak). Apple's `AVAudioUnitEffect` and Audio Units already provide dynamics processors; this code is for logic you must test or run on your own mix.

## How it works

| Concept | Formula or rule |
|---|---|
| dB to linear | `10^(dB/20)`. 0 dB = 1.0, -6.02 dB = 0.5, -12 dB = 0.25 |
| Bus tree | Effective gain is the product up the chain, which is the sum in dB. sfx -6 plus master -3 gives -9 dB |
| Ducker detector | Peak follower with 30 ms decay on the voice signal. Above -34 dB means speaking |
| Ducker gain | Smooth in dB toward `0` or `duckDb`. Going down uses `attackMs`, going up uses `releaseMs`. Hold keeps it down through gaps between words |
| One pole smoothing | `g = c*g + (1-c)*target`, `c = exp(-1/(sr * ms/1000))`. After `ms` the gain has covered 63 percent of the way |
| Limiter | `needed = ceiling/|x|` when over, else 1. `gain = min(needed, recovering)`, recovering rises toward 1 with `releaseMs` |

Defaults (starting guesses, tune by ear on real content):

| Parameter | Value | Reason |
|---|---|---|
| Duck depth | -12 dB | Clearly under the voice, music still present |
| Attack | 60 ms | First syllable is clear (measured: 63 percent in 60 ms) |
| Hold | 150 ms | Do not bounce between words |
| Release | 500 ms | Slow return avoids "pumping" (measured 739 ms to 63 percent including hold and detector decay) |
| Limiter ceiling | -1 dBFS (0.891) | Leaves room for inter sample peaks on conversion |
| Limiter release | 120 ms | Fast enough to recover, slow enough not to distort bass |

## Code walk-through

```swift
mutating func process(sidechain v: Double) -> Double {
    detector = max(abs(v), detector * coef(30))
    if linearToDb(detector) > thresholdDb { holdLeft = holdMs / 1000 * sampleRate } else if holdLeft > 0 { holdLeft -= 1 }
    let target = holdLeft > 0 ? duckDb : 0.0
    let c = target < gainDb ? coef(attackMs) : coef(releaseMs)     // down = attack, up = release
    gainDb = c * gainDb + (1 - c) * target
    return dbToLinear(gainDb)
}
mutating func process(_ x: Double) -> Double {                      // limiter
    let ceiling = dbToLinear(ceilingDb)
    let needed = abs(x) > ceiling ? ceiling / abs(x) : 1.0
    let recovering = gain * r + (1 - r) * 1.0
    gain = min(needed, recovering)
    return x * gain
}
```

Smoothing in the dB domain makes a fade sound even; smoothing linear gain sounds like it speeds up at the end.

## Pitfalls

1. **Adding linear gains.** -6 dB plus -6 dB is -12 dB, not 0.5 + 0.5. Multiply linear or add dB.
2. **Duck release too fast.** Music "breathes" after every sentence. Use 400 to 800 ms.
3. **Ducking on sfx.** Ducking music for every shot makes fights sound like a pumping compressor. Duck for voice and key stingers only.
4. **Limiter without headroom upstream.** If the mix is 6 dB over every frame, the limiter works constantly and sounds squashed. Fix levels first, limit rarely (here only during the burst).
5. **No lookahead.** This limiter reacts on the sample after the peak, so the very first peak sample is cut instantly (a hard knee) and can sound like a click on pure tones. Add a 2 to 5 ms delay line for clean results.
6. **Detector on the music bus.** A sidechain must read the voice source, otherwise the music ducks itself.
7. **Voice below threshold on quiet devices.** A soft line may never trigger. Drive ducking from "voice is playing" events, using the level detector only for live input.

## How we test it

16 checks on simulated 8 kHz signals: dB math and round trip, bus chain gain and mute, music gain at 0 dB before voice, -12 dB during, attack time constant 60 ms within 12 ms, slow release, recovery before the next line, a quiet voice below threshold never ducking, limiter peak never above the ceiling, the unlimited mix really exceeds 1.0, limiter transparent under the ceiling, limiter dips during the burst and recovers.

```
swiftc -O Mixer.swift main.swift -o /tmp/mixer && /tmp/mixer
/tmp/mixer dump /tmp/mixdata && python3 render.py /tmp/mixdata media/mixer-ducking.png
```

## Try this

1. Set release to 100 ms and look at the music peak plot. Describe what you would hear.
2. Add a `solo` flag on a bus (all others muted) and test the effective gains.
3. Add a 4 ms lookahead to the limiter with a ring buffer and assert that the peak never exceeds the ceiling even for a square wave onset.
