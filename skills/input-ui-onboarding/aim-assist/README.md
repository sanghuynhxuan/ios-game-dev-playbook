# Aim assist

![Angular slowdown, rotational pull, bullet magnetism curves and top-down effective range cones](media/aim-assist.png)

## What it is

A mobile touch and controller aim-assist module (`AimAssist.swift`) built on `simd` that layers six mechanics into a single deterministic evaluation: angular reticle slowdown inside an outer cone, active-only rotational pull inside a middle cone, bullet magnetism ray snapping inside a tight inner cone, smooth min/max distance falloff, target-switch hysteresis, and a master intensity slider (`0.0` off to `1.0` full).

## When to use / when not

Use it in mobile and controller first-person or third-person shooters where thumb aiming lacks the precision of a desktop mouse and players need subtle help tracking strafing enemies. Do not use it in mouse-driven competitive PC shooters (where rotational pull feels like interference), in pure lock-on action RPGs (use an explicit hard target-lock state machine instead), or for projectile lead prediction (compute ballistic intercept separately before passing the aim point).

## How it works

1. **Nested angular cones:** For each candidate target in range, we compute the off-axis angle `acos(clamp(dot(forward, toTarget), -1, 1))` in degrees.
   - **Outer slowdown cone (`12.0 deg`):** Applies a smoothstep friction multiplier from `1.0` at the cone edge down to `minSlowdownMultiplier = 0.42` at `0 deg`. Measured multipliers at full distance weight: `0.42x` at `0 deg`, `0.71x` at `6 deg`, and `1.00x` at `14 deg`.
   - **Middle rotational pull cone (`8.0 deg`):** Computes local yaw and pitch error in the camera's `(right, up, forward)` basis and pulls gently at up to `maxPullDegreesPerSec = 45.0 deg/s`. Pull engages ONLY when `simd_length(lookInput) >= activeInputThreshold` (`0.05`), so an idle camera never tracks enemies on its own. Pull step is clamped to `min(maxStep, remainingAngle)`, preventing overshoot even on large frame steps (`dt = 0.5 s` with `0.35 deg` remaining pulls exactly `0.3500 deg`).
   - **Inner bullet magnetism cone (`3.0 deg`):** Snaps the fired ray `bulletDirection` directly onto the target direction when `angleDeg <= bulletConeDeg * intensity` and `distanceWeight > 0`.
2. **Smooth distance falloff:** A smoothstep trapezoid zeroes assist below `minRange` (`2.0 m`, preventing violent close-quarters camera spin) and above `maxRange` (`55.0 m`, preventing cross-map lock), holding `1.0` across `[5.0 m, 35.0 m]`. At the far midpoint (`45.0 m`), measured `distanceWeight` is `0.50`.
3. **Target-switch hysteresis:** The currently locked target receives a `-switchHysteresisDeg` (`-2.5 deg`) score bonus during candidate selection. Two enemies crossing near `3.2 deg` vs `4.2 deg` keep the lock stable on the first target until the rival is clearly closer (`> 2.5 deg` better).
4. **Master intensity slider (`0.0` to `1.0`):** Scales slowdown depth, pull rate, and effective bullet-magnetism cone linearly; setting `intensity = 0.0` short-circuits all assist with zero slowdown, zero pull, and raw bullet rays. Setting `intensity = 0.5` yields a measured center slowdown of `0.71x` and halves the bullet cone to `1.5 deg`.

Tuning table and measured numbers (benchmark on Apple Silicon laptop class):

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| `slowdownConeDeg` | `12.0 deg` | GUESS | Outer cone where reticle feels slightly heavier |
| `pullConeDeg` | `8.0 deg` | GUESS | Active-only rotational tracking zone |
| `bulletConeDeg` | `3.0 deg` | GUESS | Tight inner snap for forgiving mobile shots |
| `minSlowdownMultiplier` | `0.42` | GUESS | Below `0.30` feels sticky; above `0.70` feels subtle |
| `maxPullDegreesPerSec` | `45.0 deg/s` | GUESS | Soft assist; never overpowers player stick input |
| `minRange` / `maxRange` | `2.0 m` / `55.0 m` | GUESS | Optimal plateau from `5.0 m` to `35.0 m` |
| `switchHysteresisDeg` | `2.5 deg` | GUESS | Eliminates rapid ping-pong between overlapping foes |
| Slowdown at `0 deg` / `6 deg` / `14 deg` | `0.42x` / `0.71x` / `1.00x` | MEASURED | Smoothstep profile across `12 deg` outer cone |
| Active pull at `4 deg`, `dt = 16.7 ms` | `+0.375 deg` yaw | MEASURED | Clamps strictly to remaining angle (`0.3500 deg`) |
| Evaluation throughput (4 targets) | `6.25M evals/s` (`16.00 ms` / 100k) | MEASURED | Apple Silicon laptop class, `-O` build |

## Code walk-through

Core active-only clamped rotational pull and bullet magnetism in `AimAssist.swift`:

```swift
let slowdown = slowdownCurve(angleDeg: chosen.angleDeg, distWeight: chosen.distWeight)
let adjustedLook = lookInput * slowdown

let pullStrength = pullCurve(angleDeg: chosen.angleDeg, distWeight: chosen.distWeight)
let playerInputMag = simd_length(lookInput)
var pullDeltaDeg = SIMD2<Double>.zero

if playerInputMag >= config.activeInputThreshold && pullStrength > 0.0 && dt > 0.0 {
    let localX = simd_dot(chosen.toTarget, right)
    let localY = simd_dot(chosen.toTarget, up)
    let localZ = max(1e-6, simd_dot(chosen.toTarget, forward))

    let yawErrDeg = atan2(localX, localZ) * 180.0 / Double.pi
    let pitchErrDeg = atan2(localY, hypot(localX, localZ)) * 180.0 / Double.pi
    let errVec = SIMD2<Double>(yawErrDeg, pitchErrDeg)
    let errLen = simd_length(errVec)

    if errLen > 1e-6 {
        let maxStep = config.maxPullDegreesPerSec * dt * pullStrength
        let clampedStep = min(maxStep, errLen)
        pullDeltaDeg = (errVec / errLen) * clampedStep
    }
}

let effectiveBulletCone = config.bulletConeDeg * config.intensity
let bulletMagnetized = (chosen.angleDeg <= effectiveBulletCone) && (chosen.distWeight > 0.0)
let bulletDir = bulletMagnetized ? chosen.toTarget : forward
```

- Projecting `chosen.toTarget` onto the orthonormal `(right, up, forward)` camera basis keeps yaw and pitch deltas accurate at any elevation without gimbal quirks.
- Guarding pull behind `playerInputMag >= config.activeInputThreshold` ensures the crosshair stays completely still when the player lets go of the screen or thumbstick.
- Clamping `clampedStep = min(maxStep, errLen)` guarantees stability at variable frame rates (`30 Hz` to `120 Hz`) and eliminates oscillation around the target center.

## Pitfalls

1. **Pulling while player input is zero.** Auto-tracking an enemy while the player's thumb is off the glass turns aim assist into an aimbot and disorients players who are holding an angle. Always gate rotational pull on active look or strafe input.
2. **No point-blank minimum range.** At `1 m`, a target moving `2 m/s` sweeps over `110 deg/s` across the viewport. Without `minRange` falloff, rotational pull violently whips the camera during close-quarters fights.
3. **Zero target-switch hysteresis.** When two enemies run past each other inside the cone, picking the raw minimum angle every frame causes the reticle to yank back and forth between them. Always apply a small angular bonus (`2` to `3 deg`) to the currently locked ID.
4. **Assisting through walls.** This pure math controller evaluates geometry only; in a full game, filter `targets` with a line-of-sight raycast before calling `evaluate`, otherwise slowdown leaks the positions of enemies hiding behind cover.
5. **Unclamped rotational pull step.** Multiplying `maxPullDegreesPerSec * dt` without clamping to the remaining angular error makes the crosshair overshoot and jitter left-right across the target center during frame-rate dips.

## How we test it

Compile and run the 12 deterministic checks in `main.swift`, then optionally regenerate the diagram:

```bash
swiftc -O -swift-version 5 AimAssist.swift main.swift -o /tmp/t_aim && /tmp/t_aim && rm -f /tmp/t_aim
python3 -B render.py
```

The checks verify that `intensity == 0` disables all assist, slowdown follows the smoothstep curve inside and returns `1.0` outside the cone, idle input yields zero pull, active input pulls smoothly toward the target, clamped pull never overshoots even on a `0.5 s` step, bullet magnetism snaps inside `3.0 deg` and leaves aim raw outside, distances beyond `maxRange` and below `minRange` disable assist, switch hysteresis holds lock across a `1.0 deg` crossover and switches at `5.0 deg`, unlocked selection prefers the smallest angle, `intensity = 0.5` scales slowdown and bullet cone proportionally, and replays are bit-identical.

## Try this

1. Set `switchHysteresisDeg = 0.0` and sweep two enemies across each other at `+/- 3 deg` over 60 frames; count how many times `lockedTargetID` flips compared to `2.5 deg`.
2. Add a strafe-assist input parameter (`moveInput: SIMD2<Double>`) so moving sideways also unlocks gentle rotational pull even when the look thumbstick is momentarily still, then compare how natural circle-strafing feels.
3. Replace hard bullet snap (`bulletMagnetized ? chosen.toTarget : forward`) with a partial angular blend (`50%` toward target) for sniper weapons so headshots still reward clean centering.
