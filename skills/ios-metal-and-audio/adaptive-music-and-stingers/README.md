# Adaptive Music and Stingers

![Adaptive music timeline and vertical stems](media/adaptive-music.png)

## What it is

A pure-Swift interactive music director core that synchronizes gameplay audio cues to musical time without needing `AVFoundation` during simulation or unit tests. It combines four production building blocks: a deterministic `MusicalClock` tracking BPM, time signature, bars, beats, and fractional beat phase from explicit `dt`; a quantized horizontal state scheduler (`explore -> combat -> boss -> victory`) that defers transitions to `.nextBeat` or `.nextBar` boundaries and cleanly cancels superseded requests; an equal-power crossfader (`cos(t * pi/2)`, `sin(t * pi/2)`) maintaining constant `0 dB` RMS power across transitions; a framerate-independent vertical stem mixer (`pad`, `bass`, `drums`, `lead`) driven by combat intensity `0..1`; and a beat-quantized one-shot stinger queue with cooldown spam protection.

## When to use / when not

Use this architecture for action games, RPGs, roguelikes, and platformers where music reacts smoothly to combat escalation, boss transitions, and player combos without jarring mid-measure cuts or volume dips. The director outputs normalized gains and exact event fire times that feed directly into `AVAudioEngine` player nodes or a custom DSP mixer.

Do not use this lightweight clock-and-gain controller when you need sample-accurate DAW tempo maps with continuous rubato/accelerando curves or MIDI sequencer playback; for complex non-linear scoring with hundreds of interactive transition matrices, pair your engine with FMOD or Wwise.

## How it works

1. **Musical clock:** At `120 BPM` in `4/4` time, `secondsPerBeat = 60 / 120 = 0.5 s` and `secondsPerBar = 0.5 * 4 = 2.0 s`. Quantized boundaries compute `nextStepIndex = floor(totalBeats / stepBeats + 1e-9) + 1`, guaranteeing every request snaps cleanly to the next musical subdivision (`.nextHalfBeat`, `.nextBeat`, or `.nextBar`).
2. **Equal-power crossfade:** For normalized fade progress `u` in `[0, 1]`, outgoing gain is `cos(u * pi / 2)` and incoming gain is `sin(u * pi / 2)`. Because `cos^2 + sin^2 == 1`, two uncorrelated loops stay at constant `0.00 dB` RMS power throughout the crossfade (at `u = 0.5`, each track is `0.7071`), whereas a naive linear crossfade (`0.5` each) drops to `0.5` power (`-3.01 dB`), creating an audible hollow dip in the middle of every transition.
3. **Vertical intensity stems:** Each stem maps normalized intensity `0..1` linearly over `[fadeInStart, fadeInEnd]`, then smooths its gain with framerate-independent half-life decay: `alpha = 1 - pow(0.5, dt / halfLifeSeconds)`.
4. **Quantized stingers with cooldown:** Requests snap to `.nextBeat` (or `.nextHalfBeat`) and check `scheduledTime - lastFireTime >= cooldownSeconds` so rapid combo hits cannot stack overlapping fanfares.

| Parameter or Metric | Value | Kind | Notes |
|---|---|---|---|
| Tempo / time signature | `120 BPM`, `4/4` | GUESS | Starting action-game grid (`0.5 s/beat`, `2.0 s/bar`) |
| State crossfade duration | `2.0 s` (1 bar) | GUESS | Smooth musical handoff; tune `0.5` to `4.0 s` per genre |
| Stem smoothing half-life | `0.35 s` | GUESS | Covers 50% of gain gap every `0.35 s`; `dt`-independent |
| Stem thresholds (`bass` / `drums` / `lead`) | `0.15-0.45` / `0.35-0.70` / `0.65-0.95` | GUESS | Staggered vertical escalation ranges |
| Stinger cooldown | `0.75 s` (`1.5` beats) | GUESS | Prevents overlapping combo spam |
| Equal-power RMS drift across `[0, 1]` | `2.22e-16` (`0.000 dB`) | MEASURED | Verified across 101 samples and full 16 s scenario |
| Linear vs equal-power midpoint RMS | `-3.01 dB` vs `0.00 dB` | MEASURED | Midpoint `t = 0.5` combined power comparison |
| Mid-bar request (`2.6 s`) -> bar fire | Exact `4.00 s` (Bar 2) | MEASURED | Stays 100% `.explore` until bar boundary |
| Beat-snapped stingers (`5.2, 7.7, 10.1 s`) | `5.5, 8.0, 10.5 s` | MEASURED | Exact next-beat alignment on bars 2, 4, and 5 |
| Half-life `dt`-invariance (`0.01` vs `0.05 s`) | `7.77e-16` diff | MEASURED | Identical stem gain after 1.0 s regardless of frame rate |

(All measurements produced by running `AdaptiveMusicDirector.swift` + `main.swift` on an Apple Silicon laptop class machine.)

## Code walk-through

The clock boundary math, equal-power gain law, and framerate-independent stem smoother form the core of `AdaptiveMusicDirector.swift`:

```swift
public func nextBoundaryTime(for grid: QuantizeGrid) -> Double {
    let stepBeats: Double
    switch grid {
    case .immediate: return elapsedSeconds
    case .nextHalfBeat: stepBeats = 0.5
    case .nextBeat: stepBeats = 1.0
    case .nextBar: stepBeats = Double(beatsPerBar)
    }
    let currentSteps = totalBeats / stepBeats
    let nextStepIndex = floor(currentSteps + 1e-9) + 1.0
    return nextStepIndex * stepBeats * secondsPerBeat
}

public func equalPowerCrossfade(t: Double) -> (outGain: Double, inGain: Double) {
    let u = min(max(t, 0.0), 1.0)
    let angle = u * Double.pi * 0.5
    return (cos(angle), sin(angle))
}

public mutating func step(intensity: Double, dt: Double) {
    let target = targetGain(for: intensity)
    guard dt > 0.0 else { return }
    let alpha = 1.0 - pow(0.5, dt / halfLifeSeconds)
    gain += (target - gain) * alpha
    gain = min(max(gain, 0.0), 1.0)
}
```

When `requestState` is called multiple times before the next bar arrives (for example, the player briefly enters and exits aggro range), `AdaptiveMusicDirector` cancels the superseded `pendingTransition` cleanly rather than queuing stale state changes that would fire bars later.

## Pitfalls

1. **Using linear crossfades between uncorrelated music loops.** Linear `1 - t` and `t` curves drop `-3.01 dB` at the midpoint (`0.5^2 + 0.5^2 = 0.5`), making every state switch sound like the music momentarily ducked away. Always use equal-power `cos`/`sin` curves for independent loops.
2. **Driving stem smoothing with fixed per-frame `lerp(gain, target, 0.05)`.** Hard-coded per-frame factors fade twice as fast on 120 Hz ProMotion iPhones as on 60 Hz devices. Use `1 - pow(0.5, dt / halfLifeSeconds)` so fades match across every frame rate.
3. **Queuing state requests in a FIFO list instead of replacing pending transitions.** If a player steps across a combat trigger boundary three times in two seconds, a FIFO queue will play `combat`, then `explore`, then `combat` across the next three bars. Always supersede or cancel any unfired pending transition.
4. **Firing stingers without cooldowns or quantization.** Triggering a brass hit immediately on every enemy parry creates discordant off-beat mud and clips the master bus. Snap stingers to `.nextBeat` or `.nextHalfBeat` and enforce a per-ID cooldown.
5. **Assuming game-loop `dt` equals audio hardware sample time.** In production with `AVAudioEngine`, schedule quantized fades and stinger starts using `AVAudioTime(sampleTime:)` derived from `playerNode.lastRenderTime` so audio-thread jitter stays sample-accurate even if the main thread drops a frame.

## How we test it

Compile and run all 12 checks:

```bash
swiftc -O -swift-version 5 AdaptiveMusicDirector.swift main.swift -o /tmp/t_music && /tmp/t_music && rm -f /tmp/t_music
```

Regenerate the timeline and vertical stem plot from live Swift `--dump` data:

```bash
python3 -B render.py
```

The test suite verifies exact 120 BPM 4/4 beat/bar timing, mid-bar state quantization waiting for the exact bar boundary, beat-quantized stinger firing, `gainA^2 + gainB^2 == 1.0` within `1e-5` across `[0, 1]`, `-3.01 dB` linear dip vs `0 dB` equal-power midpoint, monotonic vertical stem activation across intensity `0.0 -> 0.5 -> 1.0`, `dt`-independent half-life smoothing, clean cancellation of rapid superseded transitions, stinger cooldown spam suppression, clean crossfade completion, full 16-second scenario accuracy, and strict determinism.

## Try this

1. **Switch to 3/4 waltz time at 140 BPM:** Change `AdaptiveMusicDirector(bpm: 140.0, beatsPerBar: 3)` in `runTimelineScenario()`, re-run `python3 -B render.py`, and observe how bar boundaries and quantized transitions automatically align to `1.286 s` 3-beat bars.
2. **Add an asymmetric attack/release stem smoother:** Give `StemLayer` a fast `attackHalfLife = 0.20 s` when intensity rises (instant combat adrenaline) and a slower `releaseHalfLife = 1.20 s` when intensity falls (lingering tension after clearing a room), and verify `dt`-invariance for both directions.
3. **Add `.nextHalfBeat` combo stingers:** Schedule a rapid `"parry_spark"` stinger on `.nextHalfBeat` with a `0.25 s` cooldown during bars 3 to 5, and assert that every hit lands on exact `0.25 s` eighth-note subdivisions.
