# Animation State Machine and Phase-Synchronized Blend Tree

![1D Phase-Synchronized Blend Tree and Footstep Event Rail](media/blend-tree.png)

## What it is

A dependency-free Swift (`simd`) locomotion and action animation controller comprising four production building blocks:
1. **1D Speed Blend Tree (`BlendTree1D`)** mapping character speed (`Idle -> Walk -> Run`) to normalized weights with **normalized phase synchronization** (`phase += dt / blendedCycleDuration`), keeping mismatched stride periods in-step so feet never slide or scissor during speed changes.
2. **2D Directional Blend Space (`BlendSpace2D`)** mapping a 2D analog stick vector `(x, y)` to continuous normalized weights across `Idle`, `Forward`, `Back`, `Left`, and `Right`.
3. **Crossfade State Machine (`CrossfadeStateMachine`)** supporting smooth `0 -> 1` transitions across named states (`idle`, `locomotion`, `jump`, `attack`, `roll`) plus snap-free mid-transition interrupts via active-layer weight snapshotting.
4. **Deterministic Event Rail (`EventRail`)** firing clip-synchronized triggers (footsteps, weapon hit frames, VFX cues) at normalized times `[0, 1)` cleanly across loop wrap-arounds and multi-loop steps.

## When to use / when not

**Use it when:**
- Building third-person or top-down character locomotion where Walk (`0.90 s` cycle) and Run (`0.58 s` cycle) must blend seamlessly without foot-scissoring artifacts.
- Driving combat/action state graphs where attacks, dodges, or hit-reactions frequently interrupt an in-progress crossfade.
- Triggering audio footsteps, dust particles, or melee hit windows deterministically from animation phase without missing events when a clip wraps past `1.0`.

**Do not use it when:**
- Your 2D blend space contains dozens of asymmetric authored clips at arbitrary `(speed, turnRate)` coordinates; use Delaunay triangulation (barycentric triangle lookup) or polar gradient-band interpolation instead of a 5-node cardinal star.
- You need motion-matching over large unsegmented mocap databases rather than authored looping clips and explicit state transitions.

## How it works

### 1. 1D speed blend tree with normalized phase synchronization

Clips are sorted by speed threshold (`Idle @ 0.0 m/s`, `Walk @ 2.0 m/s`, `Run @ 6.0 m/s`). For any speed `v`, piecewise-linear weights between the two bracketing clips always sum to `1.0` (`maxErr = 0.00e+00` across `[-1.0 .. 9.0] m/s`).

If Walk (`0.90 s`) and Run (`0.58 s`) each advanced their own raw clocks, their foot strikes would drift out of phase within one second, causing legs to cancel each other into an awkward shuffle. Instead, both clips share a single normalized `phase in [0, 1)` driven by the weight-averaged cycle duration:

`blendedCycleDuration = sum_i(w_i * clip_i.cycleDuration)`
`deltaPhase = dt / blendedCycleDuration`
`phase = (phase + deltaPhase) mod 1.0`

At midpoint speed `4.0 m/s` (`50%` Walk, `50%` Run), `blendedCycleDuration = 0.740 s` (`1.351 Hz`) and `deltaPhase` matches `dt / 0.740` with `0.00e+00` error. As speed ramps smoothly from `2.0` to `6.0 m/s`, stride frequency rises monotonically from `1.111 Hz` to `1.724 Hz` with zero phase jumps.

### 2. 2D directional blend space

Given input `v = (x, y)`, clamp radial magnitude `r = min(|v|, 1.0)` and assign `wIdle = 1 - r`. For `r > 0`, unit direction `(ux, uy) = v / |v|` distributes the remaining weight `r` across the two active cardinal axes via L1 normalization (`ax / (ax + ay)` and `ay / (ax + ay)`). Every cardinal input `(0, 1), (0, -1), (-1, 0), (1, 0)` isolates `100%` of its clip, diagonals yield an exact `50/50` split, and weights sum to `1.0` everywhere (`maxErr = 5.96e-08`).

### 3. Snap-free crossfade interrupts

When `transition(to: newState, duration:)` is called while an existing transition (`idle -> locomotion` at `50/50`) is still active, the state machine snapshots the current blended weights as `sourceLayers` and scales them by `(1 - alpha)` while ramping `newState` by `alpha`. The single-frame weight jump at the instant of interruption is `0.00e+00`, and total state weight stays `1.0` (`sumErr = 5.96e-08`).

### 4. Wrap-safe normalized event rail

To evaluate events over `(prevPhase, prevPhase + deltaPhase]` in unwrapped double precision, each event `e in [0, 1)` checks integer loop indices `k` where `e + k` falls strictly inside `(start, end]`, sorted by trigger offset. A wrap-around step from `0.95` to `0.05` (`deltaPhase = 0.10`) fires `LateCue (0.98)`, `LoopStart (0.00)`, and `HitWindow (0.02)` in exact chronological order without skips or duplicates.

| Parameter / Metric | Value | Kind | Notes |
| --- | --- | --- | --- |
| Clip thresholds (`Idle / Walk / Run`) | `0.0 / 2.0 / 6.0 m/s` | GUESS | Typical third-person character locomotion speeds |
| Clip cycle durations (`Idle / Walk / Run`) | `1.40 / 0.90 / 0.58 s` | GUESS | Authored loop periods synchronized by weight |
| Default crossfade `transitionDuration` | `0.25 s` | GUESS | Crisp blend without sluggish input feel |
| Footstep event phases (`L / R`) | `0.25 / 0.75` | GUESS | Standard symmetric stride contact points |
| 1D weight sum error (`[-1..9] m/s`) | `0.00e+00` | MEASURED | Verified across 101 speed samples |
| Midpoint `4.0 m/s` period & phase error | `0.740 s` (`deltaErr = 0.00e+00`) | MEASURED | Exact `50/50` Walk/Run synchronization |
| 2D blend space sum error (`360 deg x 5 radii`) | `5.96e-08` | MEASURED | Exact cardinal isolation and `50/50` diagonal |
| Mid-transition interrupt snap jump | `0.00e+00` (`sumErr = 5.96e-08`) | MEASURED | Interrupted `Idle->Locomotion` at `50%` into `Attack` |
| Event rail accuracy (`3` Walk loops + `0.95->0.05` wrap) | `L=3, R=3`; exact chronological order | MEASURED | Zero missed or double-fired events |
| Controller throughput (`100k` ticks) | `0.125 us/tick` (`8.0 M ticks/s`) | MEASURED | 1D + 2D + SM + EventRail, Swift `-O`, Apple Silicon laptop class |

## Code walk-through

Phase-synchronized stepping (`BlendTree1D.step`) and wrap-safe event evaluation (`EventRail.evaluate`) in `AnimationBlendTree.swift`:

```swift
public mutating func step(speed: Float, dt: Float) -> (sample: BlendTree1DSample, prevPhase: Float, deltaPhase: Float) {
    let weights = evaluateWeights(speed: speed)
    let blendedDur = blendedCycleDuration(weights: weights)
    let prev = phase
    let delta = max(dt, 0.0) / blendedDur
    phase = wrapPhase(prev + delta)
    let sample = BlendTree1DSample(
        weights: weights, blendedCycleDuration: blendedDur,
        cycleFrequencyHz: 1.0 / blendedDur, normalizedPhase: phase
    )
    return (sample, prev, delta)
}

public func evaluate(prevPhase: Float, deltaPhase: Float) -> [FiredAnimationEvent] {
    guard deltaPhase > 0.0, !events.isEmpty else { return [] }
    let start = Double(prevPhase), end = start + Double(deltaPhase), eps = 1e-9
    var hits: [(offset: Double, event: AnimationEvent)] = []
    for ev in events {
        let e = Double(ev.normalizedTime)
        var k = Int(floor(start - e + eps)) + 1
        while e + Double(k) <= end + eps {
            let pos = e + Double(k)
            if pos > start + eps { hits.append((offset: pos - start, event: ev)) }
            k += 1
        }
    }
    hits.sort { abs($0.offset - $1.offset) > 1e-9 ? $0.offset < $1.offset : $0.event.name < $1.event.name }
    return hits.map { FiredAnimationEvent(name: $0.event.name, normalizedTime: $0.event.normalizedTime,
                                          stepFraction: Float(min(max($0.offset / Double(deltaPhase), 0.0), 1.0))) }
}
```

## Pitfalls

- **Evaluating events with `currPhase >= eventTime && prevPhase < eventTime` only:** That naive check fails silently whenever a clip wraps from `0.95` to `0.05` (`currPhase < prevPhase`), dropping events near `0.0` or `0.99`. Always unwrap `(prevPhase, prevPhase + deltaPhase]` so wrap-arounds and large frame hitches (`deltaPhase >= 1.0`) work identically.
- **Advancing Walk and Run clocks independently:** Blending a `0.90 s` walk with a `0.58 s` run at independent raw times causes feet to beat in and out of phase every `1.6 s`, producing visible foot sliding and leg scissoring. Synchronize locomotion clips on a shared normalized phase and verify both clips place left/right contacts at matching normalized phases (`0.25` and `0.75`).
- **Overwriting `sourceState = targetState` on a mid-fade interrupt:** If `Idle -> Walk` is at `40%` and the player hits `Attack`, resetting the outgoing source straight to `Walk` causes a `60%` pose pop in one frame. Snapshot all currently active weighted layers and decay them together by `(1 - alpha)`.
- **Using an inclusive closed interval `[start, end]` for event rails:** If a step ends right on `0.25`, a closed interval fires `Footstep_L` at the end of frame `N` AND again at the start of frame `N + 1`. Always use a half-open interval `(start, end]`.
- **Forgetting to align foot-plant phases across authored clips:** Phase synchronization assumes `phase = 0.25` means left-foot contact in *both* Walk and Run. If Run was exported starting on the right foot, add a per-clip `phaseOffset` before sampling keyframes.

## How we test it

Compile and run the standalone Swift test suite:

```bash
swiftc -O -swift-version 5 AnimationBlendTree.swift main.swift -o /tmp/t_blend && /tmp/t_blend && rm -f /tmp/t_blend
```

Regenerate the 2-panel visualization from the compiled Swift `--dump` output:

```bash
python3 -B render.py
```

The test harness runs 12 `check(...)` assertions verifying: 1D weight normalization across `[-1..9] m/s`, exact `100%` Idle at speed `0`, exact `50/50` Walk/Run weights and synchronized `0.740 s` cycle period at `4.0 m/s`, monotonic cadence rise across a Walk->Run ramp, 2D blend space normalization and cardinal isolation, `50/50` diagonal strafe split, clean `0 -> 0.5 -> 1.0` crossfade timing, zero-snap mid-transition interrupt, exact once-per-loop footstep triggering across 3 loops, wrap-around event firing (`0.95 -> 0.05` hitting `0.98`, `0.00`, `0.02` in order), multi-loop event ordering, and bit-identical determinism plus 100k-tick throughput.

## Try this

1. **Add a Sprint clip at `9.0 m/s` (`0.44 s` cycle):** Append `BlendClip1D(name: "Sprint", threshold: 9.0, cycleDuration: 0.44)` in `makeLocomotionTree()`, extend the speed ramp to `9.0 m/s`, re-run `python3 -B render.py`, and watch the cadence climb smoothly to `2.27 Hz`.
2. **Test interrupt stacking (3-way active blend):** In `main.swift`, start `idle -> locomotion (0.4 s)`, interrupt at `0.15 s` with `attack (0.3 s)`, then interrupt again at `0.10 s` with `roll (0.25 s)` and verify all 4 states blend smoothly with `sum(weights) == 1.0` and zero pop.
3. **Add a combat hit-window event pair:** Create an `EventRail` with `SwingStart (0.15)`, `HitboxOn (0.35)`, `HitboxOff (0.55)`, and `Recovery (0.85)`, and test it under a simulated `100 ms` frame hitch (`dt = 0.10 s`) to verify no event is skipped or reordered.
