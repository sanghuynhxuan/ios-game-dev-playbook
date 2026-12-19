# haptic-and-sound-feedback-map

## What it is

A unified, pure-Swift multimodal feedback dispatcher that maps semantic `GameFeedbackEvent` values (`footstep`, `coin`, `uiTap`, `hitLight`, `hitHeavy`, `crit`, `bossDeath`, `levelUp`, `error`) to structured `FeedbackBundle` recipes containing juice tier, sound cue with seeded pitch/gain jitter, haptic pattern and intensity, and visual flash/shake/hitstop hints. It enforces per-event cooldowns, global haptic rate limiting (minimum interval plus a 1-second sliding window cap), an audio voice budget with lowest-priority voice stealing, and player toggles (`muteSFX`, `hapticsEnabled`, `reduceMotion`).

## When to use / when not

Use this to decouple gameplay code from raw sound filenames and haptic hardware calls. Gameplay simply emits `dispatcher.trigger(.crit)`, and the map centralizes tuning, cooldowns, voice limits, and accessibility toggles in one testable data table.

Do not use this for continuous looping audio (engine hum, wind ambience, background music stems) or sustained custom vibration curves driven by physics velocity. Those belong in dedicated continuous audio/haptic controllers rather than one-shot event dispatch.

## How it works

Every `trigger(event)` call executes a four-stage deterministic pipeline:

1. **Per-event cooldown**: Rejects the event if `now - lastEventTime[event] < bundle.cooldownSec` (for example `60 ms` on `.coin`, `140 ms` on `.footstep`), preventing rapid pickup showers from phase-flanging identical samples.
2. **Audio cue + seeded jitter + voice stealing**: Unless `muteSFX` is true, draws two values in `[-1, 1]` from a seeded `SplitMix64` RNG to offset pitch (`+/- pitchJitterSemitones`) and gain (`10^(jitterDb / 20)`). If `activeVoices.count == maxActiveAudioVoices`, the dispatcher searches for the lowest-priority active voice strictly below the incoming sound's priority (breaking ties by oldest start time) and steals it; otherwise the incoming sound is dropped cleanly.
3. **Global haptic rate limiter**: Unless `hapticsEnabled` is false or the event has `.none`, enforces both a minimum spacing (`hapticMinIntervalSec = 45 ms`, avoiding Taptic Engine muddiness above ~22 Hz) and a sliding 1-second burst cap (`hapticMaxPerSecond = 12`). Haptics rate-limited here still allow the sound cue to play.
4. **Visual hints with Reduce Motion**: Emits `flashAlpha`, `shakeAmplitude`, and `hitstopSec`, zeroing `flashAlpha` and `shakeAmplitude` when `reduceMotion == true` while preserving `hitstopSec` so combat timing stays fair.

| Parameter / Metric | Value | Tag | Notes |
|---|---|---|---|
| `hapticMinIntervalSec` | `0.045 s` (45 ms) | GUESS | Keeps iOS Taptic Engine taps crisp instead of buzzing |
| `hapticMaxPerSecond` | `12` events/s | GUESS | Prevents hand fatigue and hardware thermal throttling |
| `maxActiveAudioVoices` | `6` voices | GUESS | Protects mix headroom on mobile speakers |
| `.coin` cooldown / pitch jitter | `0.06 s` / `+/- 2.0 st` | GUESS | Breaks up robotic repetition on coin trails |
| `.bossDeath` sound & haptic priority | `100` (highest) | GUESS | Always steals low-priority voices (`footstep = 10`) |
| 40-coin seeded pitch spread | `within +/- 2.0 st` | MEASURED | Bounded strictly inside declared range with natural variance |
| Throughput (20,000 trigger+step ops) | `3.15 ms` (`0.16 us/op`) | MEASURED | Apple Silicon laptop class (`swiftc -O`, 3,715 sounds, 3,811 haptics, 2,413 steals, 9,708 haptic limits) |

## Code walk-through

Voice-budget priority stealing guarantees that a `.bossDeath` (`priority = 100`) is never silenced by a full pool of `.footstep` (`priority = 10`) or `.coin` (`priority = 30`) cues:

```swift
if activeVoices.count >= config.maxActiveAudioVoices {
    // Find lowest-priority active voice (tie-break oldest start time).
    var victimIdx: Int? = nil
    for i in 0..<activeVoices.count {
        let v = activeVoices[i]
        if v.priority < bundle.sound.priority {
            if let best = victimIdx {
                let b = activeVoices[best]
                if v.priority < b.priority || (v.priority == b.priority && v.time < b.time) {
                    victimIdx = i
                }
            } else {
                victimIdx = i
            }
        }
    }
    if let idx = victimIdx {
        stolenFrom = activeVoices[idx].cueID
        activeVoices.remove(at: idx)
        voiceStolen = true
        stats.voicesStolen += 1
    } else {
        canPlay = false
        stats.soundsDroppedBudget += 1
    }
}
```

Because the dispatcher returns pure value structs (`ScheduledSoundCue`, `ScheduledHapticCue`, `ScheduledVisualHint`) instead of calling `AVAudioEngine` or `CoreHaptics` directly, the entire table, rate limiter, and voice stealer can be tested headlessly in milliseconds.

## Pitfalls

1. **Firing haptics on every frame of a multi-hit combo.** Triggering haptics faster than ~20 Hz turns crisp taps into an unpleasant continuous buzz and drains battery. Always gate haptics with a global minimum interval and a per-second sliding cap.
2. **Putting haptics on footsteps or rapid micro-events.** Footsteps occur several times per second; vibrating on every step numbs the player's hands and masks real combat hits. Reserve haptics for `.tactile` tier and above.
3. **Dropping new sounds when the voice pool is full without priority stealing.** If six coin chimes fill the pool right before a boss dies, a naive cap silences the boss death. Always steal the lowest-priority oldest voice when a higher-priority event arrives.
4. **Adding pitch jitter to melodic UI stingers.** Randomizing pitch on `.levelUp` or `.error` makes musical chords sound out of tune. Keep `pitchJitterSemitones = 0.0` for melodic/tonal cues and apply jitter only to percussion, coins, hits, and footsteps.
5. **Coupling `muteSFX` to `hapticsEnabled`.** Players on silent mode in public often mute audio while keeping haptics on for tactile confirmation. Keep audio, haptic, and motion toggles strictly independent.

## How we test it

Compile and run the 12 checks:

```bash
swiftc -O -swift-version 5 FeedbackMap.swift main.swift -o /tmp/t_feedback && /tmp/t_feedback && rm -f /tmp/t_feedback
```

The test suite verifies: complete catalog coverage across all 9 semantic events, independent `muteSFX`, `hapticsEnabled`, and `reduceMotion` toggles (with `hitstopSec` preserved), per-event `.coin` cooldown enforcement, global haptic minimum-interval spacing, sliding 1-second haptic burst cap and recovery, high-priority voice stealing of lowest-priority voices, low-priority sound drop when the pool holds higher-priority cues, bounded seeded pitch jitter with real spread, and bit-identical determinism across seeded runs.

## Try this

1. Add a `comboCount: Int` parameter to `trigger(_:comboCount:)` that climbs `.coin` pitch up a pentatonic scale (`+0, +2, +4, +7, +9, +12` semitones) while keeping jitter disabled on combo climbs.
2. Add haptic priority preemption so a `.bossDeath` (`priority = 100`) bypasses `hapticMinIntervalSec` when the previous haptic was a low-priority `.coin` (`priority = 25`), and assert it in `main.swift`.
3. Lower `maxActiveAudioVoices` from `6` to `3` in the benchmark loop and measure how `voicesStolen` and `soundsDroppedBudget` shift.
