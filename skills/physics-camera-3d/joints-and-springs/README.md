# Joints and Springs

![Damped harmonic oscillator curves for zeta = 0.2, 1.0, 2.0 and a 6-link XPBD chain with angle limits swinging under gravity](media/springs.png)

## What it is

Two complementary constraint toolkits in pure Swift: (1) a semi-implicit Euler spring-damper parameterized by natural angular frequency `omega0` and dimensionless damping ratio `zeta` (verified against the exact closed-form analytical damped harmonic oscillator), and (2) an Extended Position-Based Dynamics (XPBD) constraint solver combining distance constraints (with compliance `alpha`) and 3-particle hinge angle limits for multi-link ropes, capes, tails, and ragdoll limbs.

## When to use / when not

Use frequency-and-zeta springs for juicy UI motion, camera rigs, weapon sway, vehicle suspension, and soft procedural follow. Use XPBD distance and angle-limit chains for ropes, hair, chains, banners, and secondary character motion that must never explode at 60 Hz. Do not use semi-implicit Euler springs without sub-stepping when `omega0 * dt > 1.5` (use sub-stepping or the exact analytical propagator), and do not use particle-only PBD when you need rigid-body torque transfer on heavy mechanical assemblies (use impulse-based rigid joints with inertia tensors instead).

## How it works

### 1. Frequency-parameterized spring-damper

Instead of guessing raw stiffness `k` and damping `c`, choose natural frequency `omega0` (rad/s) and damping ratio `zeta`:

- `k = m * omega0^2`
- `c = 2 * zeta * sqrt(k * m)`

This splits behavior into three exact regimes:
- **Underdamped (`0 <= zeta < 1`)**: oscillates around the target with damped frequency `wd = omega0 * sqrt(1 - zeta^2)`.
- **Critically damped (`zeta = 1`)**: reaches the target as fast as possible with zero overshoot.
- **Overdamped (`zeta > 1`)**: returns sluggishly with zero overshoot along two real exponential decay roots.

Semi-implicit Euler updates velocity first (`v += ((-k * (x - target) - c * v) / m) * h`), then position (`x += v * h`). Stability requires `omega0 * h < 2` (practically `< 0.5` for good accuracy); high-stiffness springs divide `dt` into `substeps`.

### 2. XPBD distance + angle-limit chain

Each substep `h = dt / substeps`:
1. Predict unconstrained positions under gravity and linear drag (`prevPos = pos`, `pos += v * h`).
2. Reset Lagrange multipliers `lambda = 0`.
3. Repeat `iterations` times:
   - **XPBD distance constraint**: for error `C = |pB - pA| - L` and scaled compliance `alphaTilde = alpha / h^2`, compute `dLambda = (-C - alphaTilde * lambda) / (wA + wB + alphaTilde)`, accumulate `lambda += dLambda`, and shift `pA, pB` along the link axis weighted by `invMass`. Setting `alpha = 0` yields infinitely stiff PBD; `alpha > 0` yields frame-rate-independent elastic stretch.
   - **Hinge angle limit**: compute signed bend angle `theta = atan2(cross(vIn, vOut), dot(vIn, vOut))`. If `theta` falls outside `[minAngle, maxAngle]`, rotate the adjacent links around `pivot` weighted by inverse mass so link lengths stay preserved while clamping the bend.
4. Derive velocities from position deltas: `v = (pos - prevPos) / h`.

Measured results from `main.swift` (benchmark on Apple Silicon laptop class):

| Parameter / Metric | Value | Tag | Notes |
|---|---|---|---|
| `omega0` (UI / secondary motion) | `6 to 18 rad/s` | GUESS | Starting range; higher feels snappier |
| `zeta` (critically damped follow) | `0.85 to 1.0` | GUESS | `0.2 to 0.5` for bouncy feel, `1.0` for zero overshoot |
| XPBD `iterations` x `substeps` | `8 iters x 4 sub` | GUESS | Stiff 6-link chains at `60 Hz` with low stretch |
| Underdamped (`zeta = 0.2, w0 = 6`) | min `-0.525`, analytical err `0.0240` | MEASURED | `dt = 1/120 s`, `x0 = 1.0` |
| Critically damped (`zeta = 1.0`) | min `1.11e-06` (no overshoot), `2%` settle `0.992 s` | MEASURED | Faster than overdamped (`2.492 s`) |
| `O(dt)` semi-implicit Euler convergence | `120 Hz` err `0.0157` -> `240 Hz` err `0.0078` | MEASURED | Halving `dt` halves error (`2.01x`) |
| 6-link distance chain peak length error | `3.64e-04 m` (`< 1e-3 m`) | MEASURED | `0.45 m` links over 180 steps (`8 iters x 4 sub`) |
| XPBD elastic compliance (`alpha = 0.008`) | stretches to `1.1173 m` vs stiff `1.0000 m` | MEASURED | Hanging `1 kg` mass under `g = 9.81 m/s^2` |
| Angle limit (`+-35 deg`) max violation | `0.000 deg` | MEASURED | Measured across 180 steps on 6-link chain |
| High stiffness (`k = 8000` at `30 Hz`) | 1-step `|x| = 4.31e+25` vs 8 substeps `0.0060` | MEASURED | `omega0 * dt = 2.98 > 2` explodes without substeps |
| 6-link XPBD+angle chain x 2000 steps | `11.68 ms` (`0.0058 ms/step`) | MEASURED | Apple Silicon laptop class, `-O` build |

## Code walk-through

`JointsAndSprings.swift` (`solveDistance` and `solveAngleLimit`, lines 208-262) project each link length and bend angle in position space:

```swift
let error = dist - c.restLength
let alphaTilde = c.compliance / (dt * dt)
let dLambda = (-error - alphaTilde * c.lambda) / (wSum + alphaTilde)
c.lambda += dLambda
distanceConstraints[index] = c

let dir = delta * (1.0 / dist)
let corr = dir * dLambda
if !pA.isPinned { particles[c.indexA].position -= corr * pA.invMass }
if !pB.isPinned { particles[c.indexB].position += corr * pB.invMass }
```

And the hinge clamp preserves segment lengths by rotating around `pivot`:

```swift
let angle = signedAngle(from: vIn, to: vOut)
let clamped = max(ac.minAngle, min(ac.maxAngle, angle))
let correction = clamped - angle
if abs(correction) < 1e-9 { return }

let shareNext = wNext / wSum
let sharePrev = wPrev / wSum
if !pNext.isPinned {
    particles[ac.nextIndex].position = pPivot.position + vOut.rotated(by: correction * shareNext)
}
if !pPrev.isPinned {
    let back = pPrev.position - pPivot.position
    particles[ac.prevIndex].position = pPivot.position + back.rotated(by: -correction * sharePrev)
}
```

- Dividing `compliance` by `dt * dt` (`alphaTilde`) makes XPBD elasticity independent of both frame rate and substep count, unlike naive PBD stiffness factors.
- Rotating `vOut` and `back` around `pPivot` keeps the angle constraint orthogonal to distance constraints, so the two constraints do not fight each other during Gauss-Seidel iterations.

## Pitfalls

1. **Using raw `k` and `c` without `zeta`.** Changing mass `m` or stiffness `k` silently shifts a critically damped spring into oscillation or sluggish drift unless `c` is recomputed as `2 * zeta * sqrt(k * m)`.
2. **Stepping a stiff spring with a large `dt`.** Semi-implicit Euler goes unstable when `omega0 * dt > 2`. At `k = 8000` and `30 Hz`, `omega0 * dt = 2.98` and a single step diverges to `4.31e+25` in one second; either substep or use the exact closed-form step.
3. **Forgetting to reset `lambda = 0` per substep in XPBD.** Carrying `lambda` across substeps accumulates phantom spring force that makes elastic chains drift away from rest length.
4. **Solving PBD with `1` substep and `40` iterations instead of `4` substeps and `8` iterations.** Sub-stepping improves both constraint stiffness (scaling with `substeps^2`) and high-speed collision accuracy far more effectively than piling up iterations on one big step.
5. **Enforcing angle limits by moving points linearly along a perpendicular.** Linear pushes stretch adjacent segments, fighting the distance solver. Rotate around the pivot to preserve exact link length.

## How we test it

Compile and run the 12 self-contained checks:

```bash
swiftc -O -swift-version 5 JointsAndSprings.swift main.swift -o /tmp/t_joints && /tmp/t_joints && rm -f /tmp/t_joints
```

To regenerate the figure from live Swift output (`--dump`):

```bash
python3 -B render.py
```

The 12 checks verify: (1) `SpringParams.fromFrequency` exact `omega0`/`zeta` round-trip, (2) underdamped overshoot and analytical accuracy, (3) critically damped zero overshoot and fastest 2% settling time, (4) overdamped zero overshoot and analytical match, (5) `O(dt)` semi-implicit Euler convergence between `120 Hz` and `240 Hz`, (6) 6-link distance chain length error `< 1e-3 m` over 180 steps, (7) pinned anchor immovability, (8) XPBD elastic compliance stretch under gravity, (9) hinge angle-limit clamping within `+-35 deg`, (10) high-stiffness `k = 8000` stability via sub-stepping vs single-step blowup, (11) long-run chain boundedness over 300 steps, and (12) bit-identical determinism.

## Try this

1. Set `angleLimitDeg` to `nil` vs `15.0` vs `60.0` in `makeChain` inside `dumpJSON()`, re-run `render.py`, and compare how tightly the hanging chain curls.
2. Test `compliance = 0.0`, `0.001`, and `0.02` on the 6-link chain to tune the feel from steel chain to bungee cord while verifying that changing `substeps` from `2` to `8` keeps the stretch identical.
3. Replace the `SpringDamper1D.step` call inside a 2D camera follow test with `analyticalDisplacement` so the spring is unconditionally stable at any `dt`, even `0.5 s` hitch frames.
