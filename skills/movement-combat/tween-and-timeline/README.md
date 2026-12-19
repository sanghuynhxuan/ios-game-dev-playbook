# Tweens and timelines

![A timeline with sequenced and parallel tracks and their value curves](media/timeline-gantt.png)

## What it is

A tween animates one number from `from` to `to` over a duration with an easing curve, optionally with a delay, repeats and yoyo. A timeline places many tweens on one time axis (one after another, side by side, with gaps and named markers) and can be sampled at any time. Here a tween is a pure function of time, so seeking, pausing, reversing and replaying are trivial and deterministic.

## When to use / when not

Use it for UI choreography, intros and cutscenes, pickups and reward sequences, boss telegraph effects, tutorials, anything scripted. Do not use it for motion that reacts to changing input (a character following a moving target): use smoothing or a spring. Do not use it to run gameplay rules; markers are for triggering effects and sounds, not for game state that must survive a seek.

## How it works

```
value(t) = from + (to - from) * ease(progress)
local = t - delay;  local <= 0 -> from
cycle = floor(local / duration);  p = local/duration - cycle
yoyo and odd cycle -> p = 1 - p
finished (cycle >= repeatCount) -> the exact end of the last cycle
```

- **Pure function**: no stored state, so `value(at: 2.5)` costs the same as stepping there frame by frame, and gives the same number. Frame rate cannot change the result.
- **Fill backwards**: during the delay the tween shows its `from` value, so an object waiting to animate in does not flash at the wrong place.
- **Sequencing** is only arithmetic on start times: `append` starts at the cursor (end of everything so far), `parallel` starts at the same time as the previous `append`, `wait` moves the cursor.
- **Markers** are named times (`"landed"`) that the player returns exactly once when time crosses them going forward. Seeking never fires them (otherwise scrubbing to 3 s would play every sound before it).
- **Infinite repeat** has `totalDuration = infinity` and is skipped when computing where the next item starts, so put loops in their own track.

| Typical value (our starting guesses) | Range |
|---|---|
| stagger between list items | 0.03 to 0.08 s |
| intro title sequence | 2 to 5 s total |
| yoyo pulse (button glow) | 0.6 to 1.2 s per cycle |
| reward popups | 0.4 to 0.9 s, 3 to 6 tracks in parallel |

## Code walk-through

`Tween.swift` (about 120 lines, with a 5-curve easing subset so the folder stands alone).

```swift
func value(at time: Double) -> Double {
    let local = time - delay
    if local <= 0 { return from }
    var cycle = Int(local / duration)
    var p = local / duration - Double(cycle)
    if repeatCount > 0, cycle >= repeatCount { cycle = repeatCount - 1; p = 1 }
    if yoyo && cycle % 2 == 1 { p = 1 - p }
    return from + (to - from) * ease(p)
}

mutating func update(dt: Double) -> [String] {
    let prev = time
    time = min(max(time + dt * speed, 0), timeline.duration)
    guard speed > 0 else { return [] }
    return timeline.markers.filter { $0.time > prev && $0.time <= time }
        .sorted { $0.time < $1.time }.map { $0.name }
}
```

- The finished case sets `p = 1` of the last cycle, so a tween always lands exactly on its end value (or back on `from` for an even number of yoyo cycles). No floating point drift.
- `TimelinePlayer` owns only `time` and `speed`. A negative speed plays backwards; pausing is `speed = 0`.
- The half-open interval `(prev, time]` makes sure a marker exactly on a frame boundary fires once, never twice.
- `sample(at:)` returns a dictionary of key to value; you apply it to your nodes. Keeping the timeline free of references to nodes makes it testable and reusable.

## Pitfalls

1. **Accumulating `value += step` per frame.** It drifts and depends on frame rate. Compute from elapsed time.
2. **Starting a tween in the middle of a frame.** Start from the exact time the cause happened, or the first frame is short and the animation looks late.
3. **Callbacks inside tweens.** They fire again on replay and scrub. Use markers that the player owns.
4. **Two tweens fighting over the same property.** Decide ownership: the latest started track wins in `sample`, or kill the old one.
5. **Pausing with `dt = 0` in only some places.** Drive everything from one player so pause, slow motion and hit-stop work uniformly.
6. **Fire-and-forget tweens that outlive their object.** Tie their lifetime to the node, or sample from a timeline you cancel on scene exit.
7. **Float comparison of finish.** `time >= duration` works because time is clamped to the duration; do not compare for equality after accumulating.

## How we test it

`main.swift` has 14 checks: delay holds the start value then runs and holds the end; repeat restarts each cycle and lands on `to`; yoyo plays odd cycles backwards and an even count returns to `from`; `repeatCount 0` loops forever; easing applies to progress; append, parallel and wait compute the right start times and duration; sampling mid-timeline is right for every key; seeking equals frame-by-frame playing; 30 Hz and 144 Hz agree at t = 2.0; a marker fires exactly once and the timeline finishes; seeking past a marker does not fire it; speed -1 plays backwards to 0.

```
swiftc -O Tween.swift main.swift -o tween && ./tween
python3 render.py      # rewrites media/timeline-gantt.png (Pillow only)
```

## Try this

1. Build a stagger helper: `staggered(keys, delayStep: 0.05)` that appends parallel tracks with increasing `delay`.
2. Add a `loop(from:to:)` to the player so a section repeats until a flag is set, then plays the outro.
3. Drive a timeline from a slider and scrub it. Everything should show the correct frame at any position.
