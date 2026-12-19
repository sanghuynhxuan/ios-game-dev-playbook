# Camera 3D Follow Orbit

![Top-down XZ scene showing target, wall obstacle, obstructed vs ideal boom path, and boom length over time with instant pull-in and exponential half-life recovery](media/camera3d.png)

## What it is

A third-person spherical 3D orbit camera (`yaw`, clamped `pitch`, spring-arm `boomLength`) built with `simd`. It combines a Minkowski-expanded AABB spherecast for wall collision (instant pull-in so the camera never clips inside walls), frame-rate-independent half-life exponential pop-out recovery, decoupled damped target follow plus velocity look-ahead, and a strictly roll-free right-handed `lookAt` orthonormal basis and view matrix.

## When to use / when not

Use this for third-person action games, adventure explorers, over-the-shoulder shooters, and 3D platformers where the player orbits the camera around a moving character inside walled environments. Do not use it for zero-gravity 6-DOF flight simulators (which intentionally roll and pitch past `+-90 deg` using quaternions) or fixed rail cutscenes (use spline timelines instead).

## How it works

Each update step `dt` executes five decoupled stages:

1. **Safe spherical orbit angles**: `applyLookInput` wraps `yaw` cleanly into `[-pi, pi)` via `fmod` so floating-point precision never degrades after thousands of turns, and clamps `pitch` to `[-65 deg, +75 deg]` so the view vector never aligns with `worldUp = (0, 1, 0)`. The unit boom vector from pivot to camera is `(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))`.
2. **Decoupled half-life smoothing**: Every exponential filter uses `alpha = 1 - 0.5^(dt / halfLife)` so `30 Hz`, `60 Hz`, and `120 Hz` produce identical decay. Target follow (`smoothedBasePivot`) and velocity look-ahead (`lookAheadOffset`) are smoothed independently and summed (`pivot = smoothedBasePivot + lookAheadOffset`), eliminating both double-smoothing lag and `O(dt)` coupling error between frame rates.
3. **Spring-arm spherecast**: Each obstacle AABB `[min, max]` is expanded by `probeRadius` (`[min - r, max + r]`). A slab raycast from `pivot` along `boomDir` up to `targetBoomLength` guarantees that any camera placed at `hitDist - wallPullMargin` keeps Euclidean clearance strictly `>= probeRadius` from the wall.
4. **Asymmetric boom response (instant pull-in, smooth pop-out)**:
   - If `closestHit < currentBoomLength`, snap `currentBoomLength = closestHit` immediately (zero frames inside walls).
   - Otherwise, ease back toward `closestHit` using `halfLifeAlpha(dt, boomRecoverHalfLife)` so leaving a corridor feels smooth instead of snapping the camera backward.
5. **Roll-free orthonormal `lookAt` basis**: Compute `forward = normalize(pivot - eye)`, `right = normalize(cross(forward, worldUp))`, and `up = cross(right, forward)`. Because `right` is orthogonal to `worldUp`, `right.y == 0` identically (zero horizon roll), and the 4x4 right-handed view matrix places `eye` at `(0, 0, 0)` and `pivot` at `(0, 0, -currentBoomLength)`.

Measured results from `main.swift` (benchmark on Apple Silicon laptop class):

| Parameter / Metric | Value | Tag | Notes |
|---|---|---|---|
| `minPitchRad` / `maxPitchRad` | `-65 deg` / `+75 deg` | GUESS | Safe margin from `+-90 deg` gimbal singularity |
| `targetBoomLength` / `minBoomLength` | `6.0 m` / `0.6 m` | GUESS | Starting third-person framing range |
| `probeRadius` / `wallPullMargin` | `0.28 m` / `0.04 m` | GUESS | Keeps near clip plane outside solid walls |
| `boomRecoverHalfLife` | `0.25 s` | GUESS | `50%` recovery in `0.25 s`, `87.5%` in `0.75 s` |
| `followHalfLife` / `lookAheadHalfLife` | `0.12 s` / `0.20 s` | GUESS | Snappy follow with gentle look-ahead |
| Instant pull-in on wall occlusion | frame 1 `boom = 1.680 m`, clearance `0.320 m` | MEASURED | Strictly `>= probeRadius` (`0.28 m`) |
| Full wall sweep minimum clearance | `0.319 m` (boom `1.64 m` to `6.00 m`) | MEASURED | Zero frames inside obstacle across 5.2 s sweep |
| Half-life recovery (`2.0 m` -> `6.0 m`) | `4.0000 m` at `1 HL`, `5.5000 m` at `3 HL` | MEASURED | Matches exact `6 - 4 * 0.5^n` to `1e-4` |
| Frame-rate independence (`30 Hz` vs `120 Hz`) | `dBoom = 0.00e+00`, `dPos = 4.77e-07`, `dLA = 1.19e-07` | MEASURED | Machine precision agreement after `1.0 s` |
| Roll-free basis orthogonality | `|right.y| = 0.00e+00`, `orthoErr = 7.45e-09` | MEASURED | `dot(forward, toPivot) = 1.000000` |
| 16 AABB obstacles x 5000 updates | `0.63 ms` (`0.0001 ms/update`) | MEASURED | Apple Silicon laptop class, `-O` build |

## Code walk-through

`Camera3DOrbit.swift` (`update`, lines 173-207) runs the decoupled follow, spring-arm spherecast, asymmetric pull-in/pop-out, and roll-free basis build:

```swift
// 2. Damped target follow decoupled from look-ahead so both filters stay exact across frame rates.
let desiredBase = targetPos + config.pivotOffset
let followAlpha = halfLifeAlpha(dt: dt, halfLife: config.followHalfLife)
smoothedBasePivot += (desiredBase - smoothedBasePivot) * followAlpha
let pivot = smoothedPivot

// 3. Spring-arm spherecast against all obstacle AABBs.
let dir = Self.boomDirection(yaw: yaw, pitch: pitch)
var closestHit = config.targetBoomLength
for box in obstacles {
    if let hitDist = sphereCastAABB(
        origin: pivot,
        dir: dir,
        maxDistance: config.targetBoomLength,
        radius: config.probeRadius,
        box: box
    ) {
        let pulled = max(config.minBoomLength, hitDist - config.wallPullMargin)
        if pulled < closestHit { closestHit = pulled }
    }
}

// 4. Instant pull-in when occluded; smooth exponential half-life pop-out when clear.
if closestHit < currentBoomLength {
    currentBoomLength = closestHit
} else {
    let popAlpha = halfLifeAlpha(dt: dt, halfLife: config.boomRecoverHalfLife)
    currentBoomLength += (closestHit - currentBoomLength) * popAlpha
}

position = pivot + dir * currentBoomLength
return Self.buildLookAtBasis(eye: position, target: pivot)
```

- Using a Minkowski-expanded AABB (`[min - probeRadius, max + probeRadius]`) turns a 3D sphere sweep into a fast 3-axis slab test while conservatively guaranteeing the near plane stays outside every corner and face.
- Checking `closestHit < currentBoomLength` gives instant wall avoidance without adding any jitter when grazing a doorway edge, because pop-out is damped by `boomRecoverHalfLife`.

## Pitfalls

1. **Damping boom pull-in symmetrically with pop-out.** Smoothing pull-in lets the camera glide straight through a wall for 3 to 10 frames before catching up, exposing back-faced level geometry. Always pull in instantly and damp only pop-out.
2. **Raycasting with a zero-radius ray instead of a spherecast.** A zero-radius ray places the camera eye right on the wall surface, letting the perspective near clip plane (`0.1 to 0.25 m`) slice through the wall. Cast with `probeRadius > nearClip * sqrt(1 + tan^2(fov/2) * (1 + aspect^2))`.
3. **Allowing `pitch` to reach `+-90 deg`.** When `forward` becomes parallel to `worldUp`, `cross(forward, worldUp)` collapses to `(0, 0, 0)` and the camera flips upside down or produces `NaN`. Clamp pitch inside `[-75 deg, +80 deg]`.
4. **Cascading look-ahead inside the pivot follow filter.** Feeding an exponentially smoothed `lookAheadOffset` into `smoothedPivot` double-smoothes look-ahead and introduces frame-rate-dependent coupling (`3.6 mm` drift between `30 Hz` and `120 Hz` before decoupling, vs `4.8e-7 m` after decoupling).
5. **Forgetting to wrap `yaw`.** Accumulating raw mouse/stick deltas over a 2-hour play session pushes `yaw` into large floats where `sin(yaw)` loses angular precision. Wrap into `[-pi, pi)` every input step.

## How we test it

Compile and run the 12 self-contained assertions:

```bash
swiftc -O -swift-version 5 Camera3DOrbit.swift main.swift -o /tmp/t_cam3d && /tmp/t_cam3d && rm -f /tmp/t_cam3d
```

To regenerate the 2-panel occlusion diagram from live Swift output (`--dump`):

```bash
python3 -B render.py
```

The 12 checks verify: (1) pitch clamping against gimbal flip, (2) yaw wrap stability after 1000 full rotations, (3) unobstructed boom holding exact `targetBoomLength`, (4) frame-1 instant pull-in with `>= probeRadius` clearance, (5) zero wall penetration across a full sweep past a wall, (6) exact exponential half-life recovery at 1 and 3 half-lives, (7) `30 Hz` vs `120 Hz` frame-rate independence (`< 1e-3`), (8) velocity look-ahead shift and decay to zero on stop, (9) strictly roll-free orthonormal basis (`|right.y| == 0`), (10) `forward` vector alignment with pivot, (11) view matrix transforming eye to origin and pivot to `(0, 0, -boomLength)`, and (12) bit-identical determinism.

## Try this

1. Change `boomRecoverHalfLife` in `simulateWallSweep` from `0.25 s` to `0.05 s` and `0.80 s`, re-run `render.py`, and compare how sharply the camera eases back out after clearing the wall.
2. Add a second thin pillar obstacle (`0.3 m` wide) in `simulateWallSweep` and add a `0.15 s` pop-out delay timer (`popOutCooldown`) so brief glances past lampposts do not make the camera pump in and out.
3. Add an over-the-shoulder right-hand offset (`shoulderOffset = right * 0.55`) applied to `pivot` after computing the yaw basis, and verify that the spring-arm raycast originates from the character's head/neck rather than inside a wall next to the shoulder.
