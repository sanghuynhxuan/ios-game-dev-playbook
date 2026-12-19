# Projectile Ballistics and Moving-Target Lead

![Projectile Ballistics and Moving-Target Lead](media/ballistics.png)

## What it is

A self-contained Swift (`simd`) ballistics module that solves both analytic low and high launch arcs for a fixed projectile speed under gravity, computes moving-target lead intercepts (exact quadratic zero-g lead plus damped iterative ballistic lead under gravity), and simulates semi-implicit Euler flight with quadratic air drag so you can compare vacuum predictions against realistic air resistance.

## When to use / when not

**Use it when:**
- Building mortar/grenade aim previews, archer/turret AI that must lead sprinting players, or artillery range indicators.
- You want exact closed-form launch velocities when speed is fixed (or clean `nil` detection when a target is out of range).
- You need to visualize or measure how quadratic air drag degrades range and apex height relative to an idealized vacuum parabola.

**Do not use it when:**
- Projectiles are guided missiles or homing rockets whose acceleration steers continuously toward the target (use proportional navigation or steering behaviors instead).
- Strong wind shear or high drag dominates flight so heavily that a vacuum lead solver misses by several meters; in that case, pair the analytic seed with 2 to 3 shooting-method steps through the dragged Euler integrator.
- Your game uses instant hitscan weapons where zero-time raycasts are sufficient.

## How it works

### 1. Closed-form low and high ballistic arcs

For horizontal distance `d = hypot(dx, dz)`, vertical offset `dy`, launch speed `v`, and gravity `g`, substituting `t = d / (v * cos(theta))` into `y(t) = v * sin(theta) * t - 0.5 * g * t^2 = dy` yields a quadratic in `tan(theta)` with discriminant:

`D = v^4 - g * (g * d^2 + 2 * dy * v^2)`

- If `D < 0`, the target is physically unreachable at speed `v` and the solver returns `nil`.
- Otherwise, `tan(theta) = (v^2 +/- sqrt(D)) / (g * d)` yields both the **low direct arc** (`-`) and the **high lofted arc** (`+`), along with exact flight time `t` and apex altitude.

For a flat `40 m` shot at `v = 25 m/s` (`g = 9.81 m/s^2`), the low arc launches at `19.4 deg` (`t = 1.697 s`, apex `3.51 m`) while the high arc lofts at `70.6 deg` (`t = 4.806 s`, apex `28.32 m`). Both land within `0.00e+00 m` of the target.

### 2. Moving-target lead intercept

For a target at `P0` moving with constant velocity `Vt`:
1. **Linear seed:** Solve `|r + Vt * t|^2 = (v * t)^2` (a single quadratic) for the earliest positive root `t0`.
2. **Damped ballistic iteration:** Predict `P(t) = P0 + Vt * t`, solve `solveBallisticArcs` to `P(t)` to get actual ballistic flight time `t_arc`, and update `t <- t + alpha * (t_arc - t)` (`alpha = 0.7` for low arcs, `0.45` for high arcs) until `|t_arc - t| < 1e-5`.

Against a lateral target (`18 m` away, moving at `9.5 m/s`), the iterative solver converges in `6` iterations with `8.16e-05 m` impact error, whereas firing naively at the target's `t = 0` position misses by `7.54 m`.

### 3. Semi-implicit Euler with quadratic air drag

Each step applies `a = (0, -g, 0) - k * |vel| * vel`, updates `vel += a * dt`, then `pos += vel * dt`. When `k = 0`, Euler integration at `dt = 1/240 s` matches the analytic `40 m` flat range to `0.098 m`. Turning on quadratic drag (`k = 0.015 1/m`) cuts range by `10.99 m` (`39.90 -> 28.91 m`) and lowers apex height from `3.51 m` to `2.95 m`.

| Parameter / Metric | Value | Kind | Notes |
| --- | --- | --- | --- |
| Gravity `g` | `9.81 m/s^2` | GUESS | Standard Earth gravity; increase (e.g. `18..25`) for snappier arcade arcs |
| Quadratic drag constant `k` | `0.015 1/m` | GUESS | `0.5 * rho * Cd * A / m`; heavier shells use smaller `k` |
| Fixed-point damping `alpha` (low / high) | `0.70` / `0.45` | GUESS | Prevents oscillation on fast receding or lofted targets |
| Simulation timestep `dt` | `1 / 240 s` | GUESS | Keeps Euler vacuum drift below `0.10 m` over `40 m` range |
| Low vs high arc (`40 m`, `v = 25 m/s`) | `1.697 s` vs `4.806 s` | MEASURED | Apex `3.51 m` vs `28.32 m`, error `< 1e-4 m` |
| Lateral lead convergence vs naive aim | `6 iters` (`8.16e-05 m` err) vs `7.54 m` miss | MEASURED | `targetVel = (0, 0, 9.5) m/s`, `v = 28 m/s` |
| Quadratic drag shortfall (`k = 0.015`) | `-10.99 m` range, `-0.56 m` apex | MEASURED | Same `19.4 deg` launch velocity, `39.90 -> 28.91 m` |
| Ballistic lead solver throughput | `816.0 ns/solve` | MEASURED | 20k seeded solves, Swift `-O`, Apple Silicon laptop class |

## Code walk-through

The closed-form arc solver and damped lead loop in `ProjectileBallistics.swift`:

```swift
let disc = v4 - gravity * (gravity * d * d + 2.0 * dy * v2)
if disc < 0 { return nil }

let root = sqrt(disc)
let denom = gravity * d
let tanLow = (v2 - root) / denom
let tanHigh = (v2 + root) / denom
let horizDir = horiz / d

func makeSolution(tanTheta: Float) -> BallisticSolution {
    let theta = atan(tanTheta)
    let vx = speed * cos(theta)
    let vy = speed * sin(theta)
    let vel = horizDir * vx + SIMD3<Float>(0, vy, 0)
    let t = d / max(vx, 1e-6)
    let apexY = vy > 0 ? (origin.y + (vy * vy) / (2.0 * gravity)) : origin.y
    return BallisticSolution(launchVelocity: vel, launchAngleRad: theta,
                             flightTime: t, apexHeight: apexY)
}
```

And the damped fixed-point loop that turns stationary arcs into a moving-target lead solver:

```swift
for iter in 1...maxIterations {
    let predicted = targetPos + targetVel * tEst
    guard let pair = solveBallisticArcs(origin: shooterPos, target: predicted,
                                        speed: speed, gravity: gravity) else {
        return nil
    }
    let chosen = preferHighArc ? pair.highArc : pair.lowArc
    let dtErr = chosen.flightTime - tEst
    if abs(dtErr) < 1e-5 { tEst = chosen.flightTime; break }
    let alpha: Float = preferHighArc ? 0.45 : 0.7
    tEst = max(1e-4, tEst + alpha * dtErr)
}
```

The final check verifies `simd_length(landed - impact) <= 0.05` so a non-converging receding edge case never returns a bogus velocity.

## Pitfalls

- **Dividing by `d = 0` on overhead or underfoot targets:** When the target sits directly above or below the shooter (`d < 1e-5`), `gravity * d` is zero. Handle purely vertical shots with the 1D kinematic discriminant `v^2 - 2 g dy` before computing `tan(theta)`.
- **Undamped fixed-point lead oscillation:** Directly setting `tEst = chosen.flightTime` works for slow low-arc targets but can bounce between two values (or jump out of range) on high arcs and fast receding targets. Damping with `alpha` (`0.45..0.70`) and seeding from the linear intercept stabilizes convergence.
- **Comparing dragged Euler flight against coarse `dt`:** At `dt = 1/30 s`, Euler's first-order truncation error shifts a `40 m` arc by nearly a full meter. Use small fixed substeps (`1/120` to `1/240 s`) or RK4 when high ballistic accuracy matters.
- **Aiming vacuum solutions with drag enabled in gameplay:** As shown in `media/ballistics.png`, even modest drag (`k = 0.022 1/m`) drops a `38 m` shot short at `31.9 m`. Either keep `k = 0` for arcade aiming or run 2 correction iterations adding `(target - draggedLand)` back into the aim point.
- **Forgetting to interpolate the floor crossing:** Stopping on the first sample with `pos.y <= floorY` introduces up to `|v_y| * dt` of landing-position jitter. Linearly interpolating between `prevPos` and `pos` removes timestep aliasing.

## How we test it

Compile and run the standalone Swift test suite:

```bash
swiftc -O -swift-version 5 ProjectileBallistics.swift main.swift -o /tmp/t_ballistics && /tmp/t_ballistics && rm -f /tmp/t_ballistics
```

To regenerate the trajectory chart from the compiled Swift `--dump` output:

```bash
python3 -B render.py
```

The test harness runs 13 distinct `check(...)` assertions verifying: flat low-arc impact accuracy, high-arc longer flight and apex, out-of-range `nil` detection, elevated (`+12 m`) and depressed (`-20 m`) targets, exact linear zero-g lead, gravity ballistic lead against lateral, receding, and approaching 3D targets, fast-escape `nil` rejection, Euler vacuum accuracy vs analytic formula, quadratic drag range/apex reduction, and 20k-solve bit-identical determinism and throughput.

## Try this

1. **Compensate for air drag in the aim solver:** Wrap `simulateProjectile` in a 3-iteration loop that adds `target - draggedEndpoint` to a virtual aim target and re-solves `solveBallisticArcs`; watch the dragged landing error drop from `10.99 m` to `< 0.10 m`.
2. **Test high-arc mortar lead:** Pass `preferHighArc: true` into `solveBallisticLeadIntercept` for the lateral target in check #7 and observe how many iterations it takes and how far ahead of the target the mortar must aim.
3. **Add crosswind to `DragProjectileConfig`:** Replace `vel` inside the drag term with relative airspeed `vRel = vel - windVelocity`, re-run `python3 -B render.py`, and measure how a `6 m/s` headwind shifts the dragged landing point.
