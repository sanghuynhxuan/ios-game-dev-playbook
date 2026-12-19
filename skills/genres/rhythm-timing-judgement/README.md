# Rhythm timing judgement

![Rhythm timing judgement: signed error histogram overlaid on timing window bands and uncalibrated vs calibrated distributions](media/rhythm.png)

## What it is

A deterministic rhythm game timing and judgement engine supporting tap and hold notes, configurable symmetric timing windows (`Marvelous +/-22 ms`, `Perfect +/-45 ms`, `Great +/-90 ms`, `Good +/-135 ms`, `Miss > 135 ms`), signed early/late error tracking, outlier-resistant trimmed-mean audio-visual latency calibration, combo and score multiplier scaling, weighted accuracy percentage and letter grades (`S / A / B / C / D`), hold-tail release grading, and a seeded noisy-player simulator.

## When to use / when not

Use this engine for lane-based rhythm games (tap/hold charts), beat-synced combat parry windows, music-driven mini-games, or automated latency-calibration QA harnesses where timing fairness directly decides whether players trust your input feel.

Do not use this discrete chart-event matcher for free-form audio beat detection from raw microphone streams (use an FFT onset detector first to emit timestamped beat events, then feed those timestamps into this judgement core).

## How it works

1. **Offset-adjusted signed error.** Every raw input timestamp `rawTimeMs` is shifted by the calibrated `audioOffsetMs` before comparing against the target beat timestamp:

```
songTime      = rawTimeMs - audioOffsetMs
signedErrorMs = songTime - targetTimeMs      // < 0 is EARLY, > 0 is LATE
```

2. **Timing window classification and duplicate prevention.** On `processTap(lane:rawTimeMs:)`, the engine first calls `advanceClock` to auto-miss any pending notes that passed `hitTimeMs + 135 ms`, resetting combo to `0`. It then matches only the earliest `.pending` note in that lane inside `[-135 ms, +135 ms]`. Once matched, tap notes transition to `.completed` and hold notes transition to `.holding`, making double-scoring impossible.
3. **Hold-note head and tail grading.** Hold notes judge both the initial press (`isHoldTail == false`) and the subsequent release (`isHoldTail == true`). Releasing slightly early inside `[-135 ms, 0]` downgrades the tail (for example `-70 ms` scores `Great`), while dropping a hold earlier than `-135 ms` records `.miss` and breaks combo.
4. **Trimmed-mean latency calibration.** Bluetooth earbuds and mobile audio pipelines frequently add `+30` to `+150 ms` of constant latency. Players tapping to a calibration metronome also make occasional wild misfires (`-140 ms` or `+165 ms`) that skew an ordinary arithmetic mean. `LatencyCalibrator.estimateOffsetMs` sorts all calibration tap errors, discards the top `20%` and bottom `20%`, and averages the central `60%`.
5. **Weighted accuracy and grading.** Each judgement contributes a weight (`Marvelous = 1.00`, `Perfect = 0.90`, `Great = 0.65`, `Good = 0.35`, `Miss = 0.00`). Accuracy is `(sum(weights) / totalJudgements) * 100%`, mapping cleanly to `S >= 95%`, `A >= 88%`, `B >= 75%`, `C >= 60%`, `D < 60%`.

### Parameters and measured noisy-player simulation results

| Parameter / Metric | Value | Kind | Notes |
|---|---|---|---|
| Timing windows (`Marvelous / Perfect / Great / Good`) | `22 / 45 / 90 / 135 ms` | GUESS | Arcade-grade symmetric windows around `0 ms` |
| Trimmed-mean trim fraction | `20%` each tail | GUESS | Keeps central 60% of calibration taps |
| Simulated player true latency / jitter | `+42.0 ms` / `sigma = 16.0 ms` | GUESS | 160-note chart (186 total judgements incl. 26 holds) |
| Trimmed-mean recovered offset (with 3 wild outliers) | `+42.88 ms` (`0.88 ms` error) | MEASURED | Recovers true `+42 ms` within 1 ms despite outliers |
| Uncalibrated run (`0 ms` offset) | `82.1%` (Grade `B`), `23` Marvelous, mean `+40.9 ms`, score `411,165` | MEASURED | Apple Silicon laptop class, deterministic SplitMix64 |
| Calibrated run (`+42.88 ms` offset) | `98.1%` (Grade `S`), `150` Marvelous, mean `-2.0 ms`, score `533,667` | MEASURED | 6.5x more Marvelous hits on identical raw taps |

## Code walk-through

The trimmed-mean calibrator and tap matcher in `RhythmJudgement.swift` keep latency recovery immune to outlier misfires and guarantee each note is judged once:

```swift
public static func estimateOffsetMs(rawErrorsMs: [Double], trimFraction: Double = 0.20) -> Double {
    guard !rawErrorsMs.isEmpty else { return 0.0 }
    let sorted = rawErrorsMs.sorted()
    let n = sorted.count
    let trimCount = min((n - 1) / 2, Int(floor(Double(n) * max(0.0, min(0.45, trimFraction)))))
    let slice = sorted[trimCount..<(n - trimCount)]
    let sum = slice.reduce(0.0, +)
    return sum / Double(slice.count)
}

@discardableResult
public mutating func processTap(lane: Int, rawTimeMs: Double) -> JudgementEvent? {
    advanceClock(rawTimeMs: rawTimeMs)
    let songTime = rawTimeMs - audioOffsetMs

    var bestIdx: Int? = nil
    for i in chart.indices {
        if noteStates[i] != .pending || chart[i].lane != lane { continue }
        let err = songTime - chart[i].hitTimeMs
        if abs(err) <= windows.goodMs {
            bestIdx = i
            break
        }
        if chart[i].hitTimeMs > songTime + windows.goodMs { break }
    }

    guard let idx = bestIdx else { return nil }
    let note = chart[idx]
    let signedErr = songTime - note.hitTimeMs
    let j = windows.classify(absErrorMs: abs(signedErr))
    noteStates[idx] = note.isHold ? .holding : .completed
    return record(noteId: note.id, isHoldTail: false, judgement: j, signedErrorMs: signedErr)
}
```

- Calling `advanceClock` at the start of every tap and release ensures missed earlier notes reset combo before the newly tapped note increments it, keeping `maxCombo` honest.
- Matching the earliest `.pending` note in chronological order guarantees fast streams never accidentally steal a future note ahead of an active one.
- Subtracting `audioOffsetMs` once in `songTime = rawTimeMs - audioOffsetMs` keeps tap judging, hold-tail judging, and auto-miss clocks perfectly synchronized.

## Pitfalls

1. **Using a plain arithmetic mean for calibration.** One distracted `+300 ms` misfire in a 12-tap calibration sequence drags a plain mean off by `+25 ms` (an entire Marvelous window). Always use a trimmed mean or median.
2. **Judging against frame time instead of audio DSP clock.** Querying `CACurrentMediaTime` after frame presentation adds 16 to 33 ms of jitter on 60 Hz devices and drifts relative to the playing audio track. Feed timestamps derived from the audio engine's playback clock.
3. **Forgetting to auto-miss untouched notes before scoring the next tap.** If a player skips note 2 and taps note 3 cleanly, judging note 3 before flushing note 2's miss grants a bogus continuous combo across the skipped beat. Always run `advanceClock` first.
4. **Discarding error sign (`abs(err)` too early).** Players cannot diagnose whether their calibration offset is too high or too low unless you preserve signed error (`negative = early`, `positive = late`) and surface early/late counts or an error bar.
5. **Re-matching an already judged note on bouncy taps.** Failing to mark tapped notes `.completed` or `.holding` lets rapid double-taps score the same note twice within the `+/-135 ms` window.

## How we test it

Compile and run the 13 verification checks:

```
swiftc -O -swift-version 5 RhythmJudgement.swift main.swift -o /tmp/t_rhythm && /tmp/t_rhythm && rm -f /tmp/t_rhythm
python3 -B render.py
```

`main.swift` verifies: exact `0 ms` hit scoring Marvelous; exact boundary classification at `22, 45, 90, 135 ms`; preservation of signed early/late errors and counters; auto-miss past `+135 ms` resetting combo; rejection of duplicate taps on an already judged note; separate head and tail judging on hold notes while ignoring mid-hold taps; early hold releases downgrading to Great (`-70 ms`) or breaking combo (`-220 ms`); trimmed-mean calibration recovering `+42 ms` within `3 ms` despite 4 extreme outliers; exact weighted accuracy (`88.75%` -> `A`) and `S / A / B / C / D` grade cutoffs; noisy-player calibration recentering mean error from `+40.9 ms` to `-2.0 ms` and lifting accuracy from `82.1%` (`B`) to `98.1%` (`S`); and bit-exact determinism.

## Try this

1. Replace `LatencyCalibrator.estimateOffsetMs`'s `trimFraction` with `0.0` (plain mean) in `main.swift` check 8 and observe how the four outlier misfires corrupt the `+42 ms` latency recovery.
2. Add a stricter "Tournament Mode" `TimingWindows(marvelousMs: 15, perfectMs: 30, greatMs: 60, goodMs: 95)` and re-run `simulateNoisyPlayer` to compare the calibrated accuracy and grade against the default windows.
3. Add a dynamic live auto-offset nudge that adjusts `audioOffsetMs` by `0.05 * signedErrorMs` on every non-miss hit, and test whether it converges toward `+42 ms` over the 160-note showcase chart without a separate calibration step.
