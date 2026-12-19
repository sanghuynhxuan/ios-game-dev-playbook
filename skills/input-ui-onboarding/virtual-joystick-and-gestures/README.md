# Virtual joystick and gestures

![Floating thumbstick geometry and rescaled dead-zone power response curves](media/joystick.png)

## What it is

A deterministic touch input layer with two building blocks: a virtual thumbstick (`VirtualJoystick.swift`) supporting fixed and floating origins, a rescaled radial dead zone, outer radius clamping, power-curve sensitivity shaping, and optional 4-way or 8-way cardinal snapping; plus a single-touch gesture recogniser (`GestureRecogniser.swift`) that classifies tap, double-tap, long-press hold, and 4-way or 8-way swipes from explicit `(dt, point)` updates.

## When to use / when not

Use it for mobile action games, twin-stick shooters, isometric RPGs, and touchscreen platformers where thumb drift, jittery micro-movements, or ambiguous swipe vs tap touches ruin game feel. Do not use it for multi-finger pinch-to-zoom camera controllers (build a two-pointer centroid/span tracker instead) or for UIKit/SwiftUI standard scroll views and buttons where system gesture recognisers already handle accessibility and palm rejection.

## How it works

1. **Floating vs fixed origin:** In `.floating(activationZone:restOrigin:followOverflow:)` mode, a touch-down inside the left-half activation zone snaps `origin` directly to the finger so the player never hunts for a tiny pad. Optional `followOverflow` drags the origin along once the finger exceeds `outerRadius`, preventing the thumb from drifting far past the rim. In `.fixed` mode, touches within `1.5 * outerRadius` immediately register an offset from the pinned origin.
2. **Rescaled radial dead zone:** Naive dead zones zero out `r <= dz` and return raw `r` above it, creating an instant speed jump from `0.0` to `0.18` at the boundary. Instead, we normalize distance `normR = min(1, r / outerRadius)` and rescale the active span `[dz, 1]` back to `[0, 1]`:
   - `rescaled = (normR - dz) / (1 - dz)` for `normR > dz`, else `0`
   - Measured with `dz = 0.18` and `exp = 1.8`, moving just `0.01` past the dead zone yields `0.000359` instead of jumping to `0.19`.
3. **Power response curve:** Raising `rescaled` to `responseExponent` (`1.5` to `2.0`) compresses the low end for fine aiming or slow walking while still reaching `1.0` at the outer rim. At 50% active travel (`normR = 0.59`), measured outputs are `0.500` (linear, `exp = 1.0`), `0.287` (`exp = 1.8`), and `0.250` (`exp = 2.0`).
4. **Cardinal snap:** Optional `.fourWay` or `.eightWay` quantizes `atan2(dy, dx)` to `pi / 2` or `pi / 4` increments after the dead zone, turning a 38 deg push into `45.0 deg` (8-way) or `0.0 deg` (4-way).
5. **Deterministic gesture classification:** `TouchGestureRecogniser` advances an internal clock strictly via `step(dt:)`. Movement beyond `movementSlop` (`14 pt`) locks out tap and long-press. Holding inside slop until `longPressDuration` (`0.45 s`) fires `.longPress` once and suppresses `.tap` on touch-up. Releasing inside slop before `tapMaxDuration` (`0.25 s`) fires `.doubleTap` if a prior tap occurred within `doubleTapWindow` (`0.30 s`) and `doubleTapMaxDistance` (`36 pt`), otherwise `.tap`. Dragging past `minSwipeDistance` (`32 pt`) at `distance / duration >= minSwipeVelocity` (`220 pt/s`) emits `.swipe`.

Tuning table and measured numbers (benchmark on Apple Silicon laptop class):

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| `outerRadius` | `64.0 pt` | GUESS | Comfortable thumb sweep on iPhone screens |
| `deadZoneFraction` | `0.18` (`11.5 pt`) | GUESS | Filters thumb roll without feeling sluggish |
| `responseExponent` | `1.8` (range `1.5` to `2.0`) | GUESS | Fine micro-control below 50% travel |
| `movementSlop` | `14.0 pt` | GUESS | Distinguishes tap jitter from intentional drag |
| `longPressDuration` | `0.45 s` | GUESS | Clear separation from `tapMaxDuration = 0.25 s` |
| `minSwipeVelocity` | `220.0 pt/s` | GUESS | Prevents slow drags from firing dash swipes |
| Output just outside dead zone (`dz + 0.01`) | `0.000359` | MEASURED | Smooth ramp from zero, no jump discontinuity |
| Output at 50% active travel (`exp = 1.8`) | `0.287` | MEASURED | Compared to `0.500` linear and `0.250` at `exp = 2.0` |
| Joystick update throughput | `64.39M ops/s` (`3.11 ms` / 200k) | MEASURED | Apple Silicon laptop class, `-O` build |

## Code walk-through

Core rescaled curve and touch update in `VirtualJoystick.swift`:

```swift
public static func evaluateCurve(
    normalizedRadius: Double,
    deadZone: Double,
    exponent: Double
) -> Double {
    let clamped = min(max(normalizedRadius, 0.0), 1.0)
    if clamped <= deadZone {
        return 0.0
    }
    let span = max(1e-9, 1.0 - deadZone)
    let rescaled = (clamped - deadZone) / span
    return pow(rescaled, exponent)
}

private func updateFromTouch(_ point: Vec2) {
    var delta = point - state.origin
    var dist = delta.length

    if case .floating(let zone, _, let followOverflow) = config.mode,
       followOverflow, dist > config.outerRadius {
        let dir = delta * (1.0 / dist)
        state.origin = zone.clamped(state.origin + dir * (dist - config.outerRadius))
        delta = point - state.origin
        dist = delta.length
    }

    let clampedDist = min(dist, config.outerRadius)
    let normR = clampedDist / config.outerRadius
    state.normalizedDistance = normR
    guard dist > 1e-9 else {
        state.knobPosition = state.origin
        state.output = .zero
        return
    }
    let unitDir = delta * (1.0 / dist)
    state.knobPosition = state.origin + unitDir * clampedDist
    let mag = Self.evaluateCurve(
        normalizedRadius: normR,
        deadZone: config.deadZoneFraction,
        exponent: config.responseExponent
    )
    state.output = mag > 0 ? snappedDirection(unitDir) * mag : .zero
}
```

- `evaluateCurve` is pure and stateless, so unit tests and plotting tools sample the exact same math as runtime touch handling.
- Clamping `state.origin` inside `zone` during `followOverflow` keeps the floating stick from sliding into HUD buttons on the right side of the screen.
- `TouchGestureRecogniser` keeps time deterministic by accumulating `dt` in `step(dt:)` instead of reading wall-clock `Date()` or `CACurrentMediaTime()`.

## Pitfalls

1. **Unscaled dead zone jump.** Returning raw `(r / R)` once `r > dz` causes characters to lurch suddenly when leaving the dead zone. Always rescale `[dz, 1]` to `[0, 1]` before applying the exponent.
2. **Axial (per-axis) dead zone on a radial stick.** Zeroing `x` and `y` independently creates sticky vertical and horizontal corridors where diagonal aim snaps abruptly to the axes. Always compute the dead zone on radial length `sqrt(x*x + y*y)`.
3. **Forgetting to cancel tap after long-press.** If `touchUp` still checks duration or distance without tracking `longPressFired`, releasing a hold can fire both `.longPress` and a phantom `.tap`.
4. **Measuring swipe velocity without a minimum distance.** Tiny 2-pixel jitter over a single 8 ms frame (`120 Hz`) computes `250 pt/s` and falsely triggers swipes. Require both `distance >= minSwipeDistance` and `velocity >= minSwipeVelocity`.
5. **Tracking touches without touch IDs.** On multi-touch screens, a second finger tapping the fire button will hijack the left thumbstick unless every touch event checks `activeTouchID == id`.

## How we test it

Compile and run the 12 deterministic checks in `main.swift`, then optionally regenerate the diagram:

```bash
swiftc -O -swift-version 5 VirtualJoystick.swift GestureRecogniser.swift main.swift -o /tmp/t_joystick && /tmp/t_joystick && rm -f /tmp/t_joystick
python3 -B render.py
```

The checks verify exact zero output inside the dead zone, smooth ramp just outside the dead zone (`0.000359`), outer clamping to magnitude `1.0` and knob radius `64 pt`, power-curve mid-range shaping (`0.500` vs `0.287` vs `0.250`), floating origin snap and zone rejection, 4-way and 8-way cardinal snapping, tap within slop, long-press hold firing once and cancelling tap, fast 8-way swipe vs rejected slow drag, 4-way swipe classification, double-tap inside window vs expired second tap, and bit-identical deterministic replay.

## Try this

1. Lower `deadZoneFraction` from `0.18` to `0.05` and simulate `+/- 4 pt` resting thumb jitter; observe how quickly unintended creep starts when the dead zone is too tight.
2. Switch `responseExponent` between `1.0` (linear) and `2.2` while plotting an aiming sweep from 20% to 70% stick travel to feel how much extra micro-aim resolution the higher exponent gives.
3. Add a configurable `doubleTapSuppressesFirstTap` flag to `TouchGestureRecogniser` that delays emitting `.tap` until `doubleTapWindow` expires, and measure the extra 300 ms latency cost on single-tap responsiveness.
