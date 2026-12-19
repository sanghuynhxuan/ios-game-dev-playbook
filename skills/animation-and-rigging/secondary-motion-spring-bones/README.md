# Secondary Motion: Inertial Verlet Spring-Bone Chain

![Spring-Bone Sprint Lag Overshoot and Torso Sphere Collider](media/spring-bones.png)

## What it is

A dependency-free Swift (`simd`) secondary-motion solver for hair, capes, scarves, ribbons, and pendants driven by an animated parent transform (`rootPosition`, `rootRotation`). Each frame integrates inertial Verlet motion under rest-pose stiffness pullback, exponential velocity damping, gravity, and wind, then runs momentum-conserving symmetric Position-Based Dynamics (PBD) length relaxation plus an exact sphere-shell collision projection so trailing chains wrap around character torso/head colliders without clipping or stretching.

## When to use / when not

**Use it when:**
- Adding lively inertial follow-through to character hair strands, ponytails, cloaks, scarves, belts, or hanging props without paying for a full cloth mesh or rigid-body ragdoll.
- You need guaranteed bone-length preservation, frame-hitch stability via automatic substepping, and deterministic replays across devices.
- Character torso/head volumes can be approximated cleanly with a handful of sphere (or sphere-chain capsule) colliders.

**Do not use it when:**
- Simulating wide 2D cloth sheets that must wrinkle, fold, and collide against themselves (self-collision cloth requires a 2D mesh with shear/bending springs and spatial-hash triangle collision).
- You need two-way physics where the cape pulls the character backward or interacts with rigid-body props in the scene.

## How it works

### 1. Substepped Verlet integration with rest-pose stiffness

To stay stable across variable frame times (including `66.7 ms` / `15 Hz` hitches), `step(rootPosition:rootRotation:dt:)` splits `dt` into `ceil(dt / maxSubstepDt)` substeps (`maxSubstepDt = 1/120 s`), linearly interpolating `rootPosition` and shortest-arc slerping `rootRotation` across substeps. For each dynamic node `i = 1..n-1`:

`restAnchor[i] = root + sum_{k=0..i-1}(rootRot * localRestDir[k] * restLength[k])`
`vel = (curr - prev) * exp(-damping * subDt)`
`accel = gravity + wind + (restAnchor[i] - curr) * stiffness`
`next = curr + vel + accel * subDt^2`

Comparing a `15 Hz` (`66.7 ms` hitch) simulation against a `120 Hz` reference over `1.0 s` of sprinting yields a tip position difference of just `3.46e-06 m`.

### 2. Symmetric PBD relaxation and exact sphere-bone-shell projection

During the `8` relaxation iterations, interior segments split their length correction `50/50` between parent and child (while the pinned root stays fixed at `invMass = 0`), with radial sphere push-out applied inside the loop so upstream nodes react naturally to torso contact.

After symmetric relaxation converges, a single final root-to-tip pass projects any sphere-contacting node onto the exact intersection circle of two spheres: `sphere(parent, L)` and `sphere(collider.center, collider.radius + nodeRadius + pad)`. By the law of cosines on the `(parent, colliderCenter, node)` triangle:

`a = (d^2 + L^2 - R^2) / (2 * d)`, `h = sqrt(max(0, L^2 - a^2))`
`p_new = parent + u * a + v * h`

This satisfies **both** exact bone length (`worstLenErr = 1.04e-07 m` under simultaneous sprint, wind, and collision) **and** strict sphere clearance (`minClearance = +0.0151 m` outside radius `r`) simultaneously in one step.

| Parameter / Metric | Value | Kind | Notes |
| --- | --- | --- | --- |
| Default `stiffness` / `damping` | `24.0 1/s^2` / `4.5 1/s` | GUESS | Balanced cloth drape with smooth damped settling |
| `maxSubstepDt` / `constraintIterations` | `1 / 120 s` / `8` | GUESS | Hitch-proof integration and smooth wave propagation |
| `nodeRadius` | `0.015 m` | GUESS | Keeps visual cloth mesh clear of collider surface |
| Stationary settling speed (`3.0 s`) | `3.65e-04 m/s` (`tipY = 0.425 m`) | MEASURED | Clean convergence to gravity/rest equilibrium |
| Sprint lag (`+6 m/s`, `0.5 s`) & stop swing | `0.771 m` lag, `+0.697 m` swing | MEASURED | Settles cleanly to `1.25e-03 m/s` post-stop |
| Worst bone length error under stress + collision | `1.04e-07 m` | MEASURED | 6-segment cape under oscillation, wind, and sphere contact |
| Sphere collider minimum clearance | `+0.0151 m` (`>= 0`) | MEASURED | Zero penetration across all 240 stress frames |
| Stiffness comparison (`k = 60` vs `k = 4`) | `0.192 m` vs `0.854 m` tip disp | MEASURED | `4.4x` tighter rest-pose retention under `10 m/s^2` wind |
| Frame-hitch stability (`15 Hz` vs `120 Hz`) | `3.46e-06 m` tip diff | MEASURED | Substepping eliminates variable-`dt` drift |
| Throughput (`10` bones + `2` sphere colliders) | `2.244 us/step` | MEASURED | 20k steps, Swift `-O`, Apple Silicon laptop class |

## Code walk-through

The symmetric PBD relaxation and exact sphere-bone-shell intersection in `SpringBoneChain.swift`:

```swift
// Symmetric PBD relaxation (momentum-conserving; root pinned with invMass = 0)
for _ in 0..<config.constraintIterations {
    positions[0] = subRootPos
    for i in 1..<positions.count {
        let a = positions[i - 1], b = positions[i]
        let delta = b - a, dist = simd_length(delta), length = restLengths[i - 1]
        if dist > 1e-6 {
            let corr = delta * ((dist - length) / dist)
            if i == 1 {
                positions[1] = b - corr
            } else {
                positions[i - 1] = a + corr * 0.5
                positions[i] = b - corr * 0.5
            }
        }
    }
    // Sphere push-out during relaxation so upstream links bend around torso
}

// Exact simultaneous bone-length + sphere-surface projection
private static func projectOutsideSphereOnBoneShell(
    parent: SIMD3<Float>, length: Float, candidate: SIMD3<Float>,
    sphereCenter: SIMD3<Float>, sphereRadius: Float, fallbackDir: SIMD3<Float>
) -> SIMD3<Float> {
    let pToC = sphereCenter - parent, d = simd_length(pToC)
    if d > 1e-5 && sphereRadius < (d + length - 1e-5) && abs(d - length) < sphereRadius {
        let u = pToC / d
        let a = (d * d + length * length - sphereRadius * sphereRadius) / (2.0 * d)
        let h = sqrt(max(0.0, length * length - a * a))
        let candRel = candidate - parent
        let perp = candRel - u * simd_dot(candRel, u)
        let v = simd_length(perp) > 1e-5 ? simd_normalize(perp) : safeNormalize(simd_cross(u, SIMD3(0, 1, 0)), fallback: fallbackDir)
        return parent + u * a + v * h
    }
    return sphereCenter + safeNormalize(candidate - sphereCenter, fallback: fallbackDir) * sphereRadius
}
```

## Pitfalls

- **Using one-way parent-to-child constraints during Verlet integration:** Pulling `positions[i]` toward `positions[i - 1]` without applying an equal-and-opposite reaction to the parent is non-conservative: it pumps artificial whip energy into the chain, causing zig-zag kinking during sprints and preventing stationary chains from settling. Always run symmetric `50/50` PBD relaxation first, and reserve root-to-tip projection strictly for the final exact-length polish pass.
- **Teleporting the character across a portal or cutscene cut:** Verlet velocity is implicit (`curr - prev`). Jumping `rootPosition` by `50 m` in one frame injects a `6,000 m/s` velocity impulse that explodes the cape. Reset `prevPositions = positions` (or translate all nodes by the teleport delta) whenever the character teleports.
- **Alternating naive radial sphere push-out and naive length clamping:** Pushing a node radially out of a sphere stretches its bone; clamping the bone length afterward pulls the node back inside the sphere, leaving visible jitter or clipping. Solving the intersection circle of `sphere(parent, L)` and `sphere(collider, R)` satisfies both constraints simultaneously.
- **Skipping substepping on frame hitches (`dt > 30 ms`):** Explicit spring acceleration `stiffness * dt^2` becomes unstable when `stiffness * dt^2 > 1` and changes effective drag when `dt` fluctuates. Cap substeps at `maxSubstepDt` (`1/120 s`) and interpolate root transforms across substeps.
- **Evaluating `restTarget` from mutated in-place parent positions during integration:** Mutating `positions[i - 1]` before computing node `i`'s stiffness target introduces directional bias down the chain. Snapshot `oldPositions` before the Verlet loop and integrate each node cleanly against the root-frame rest chain.

## How we test it

Compile and run the standalone Swift test suite:

```bash
swiftc -O -swift-version 5 SpringBoneChain.swift main.swift -o /tmp/t_spring && /tmp/t_spring && rm -f /tmp/t_spring
```

Regenerate the 2-panel visualization from the compiled Swift `--dump` output:

```bash
python3 -B render.py
```

The test harness runs 12 `check(...)` assertions verifying: stationary gravity/rest settling (`< 1e-3 m/s`), sprint trailing lag behind `+6 m/s` root motion, sudden-stop damped forward swing and smooth settling, `< 1e-4 m` segment-length accuracy under simultaneous oscillation/wind/collision, stiffness scaling (`k = 60` vs `k = 4`), zero sphere-collider penetration (`minClearance >= 0`), `+Z` wind deflection, `15 Hz` frame-hitch substep stability vs `120 Hz`, damping overshoot reduction, animated root-rotation rest tracking, 10-bone + 2-collider throughput benchmark, and bit-identical determinism.

## Try this

1. **Simulate a stiff ponytail vs silky scarf:** In `dumpVisualData()`, raise `stiffness` from `14.0` to `85.0` and `damping` from `2.8` to `6.0`, re-run `python3 -B render.py`, and compare the sprint trail angle and sudden-stop overshoot.
2. **Add a second collider for the character's head/backpack:** Append `SphereCollider(center: SIMD3<Float>(0.06, 1.32, 0.0), radius: 0.16)` in `dumpVisualData()`'s Panel 2 setup, re-render `media/spring-bones.png`, and verify the upper segments deflect cleanly around both spheres without losing bone length.
3. **Add gusting sinusoidal wind:** Replace the constant `wind2` vector in `dumpVisualData()` with a time-varying gust `SIMD3<Float>(8.0 + 6.0 * sin(t * 7.0), 0, 0)` and log `maxLengthError()` and `minSphereClearance` across the whole animation.
