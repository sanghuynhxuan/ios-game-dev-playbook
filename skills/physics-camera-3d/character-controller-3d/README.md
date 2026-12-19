# Character Controller 3D

![Side-view cross-section showing 3D capsule trajectory over flat floor, 30-degree ramp, 3 stairs, downhill crest with vs without ground snap, and 60-degree steep wall stop](media/controller3d.png)

## What it is

A kinematic 3D vertical capsule character controller built with `simd` that handles analytic collision against planes, AABBs, and oriented boxes/ramps (OBBs), multi-iteration collide-and-slide velocity projection, walkable slope enforcement (`dot(n, up) >= cos(maxSlopeDeg)`), stair auto-step-up with ceiling headroom verification, anti-tunneling substepping, and downward ground snapping when walking over downhill crests.

## When to use / when not

Use a kinematic capsule controller for first-person and third-person player characters where crisp, predictable game feel (instant stops, clean stair climbing, zero bouncing over ridges, strict slope limits) matters more than physical torque response. Do not use it for rolling boulders, vehicles, ragdolls, or crates that need real angular momentum and stacked mass reactions (use a dynamic rigid-body solver for those).

## How it works

The character is an upright capsule (`center`, `radius`, `halfHeight`; total height `2 * (halfHeight + radius) = 1.80 m`). Each fixed step `dt` executes four stages:

1. **Exact analytic capsule-vs-box queries**: For an OBB with orthonormal columns `basis`, the capsule's inner segment `[p0, p1]` is transformed into local box space (`basis.transpose * (p - center)`). A slab test catches interior core intersections; otherwise, exact piecewise-quadratic breakpoints on `[0, 1]` locate the unique closest point on the segment to `[-h, +h]` with zero iteration error.
2. **Substepped horizontal collide-and-slide**: Any horizontal displacement larger than `0.35 * radius` is subdivided so fast movement cannot tunnel through thin walls. For each contact:
   - **Walkable (`n.y >= cos(maxSlopeDeg)`)**: lift vertically along the ramp (`pen / n.y`) so 30-degree climbs keep smooth speed without sliding backward.
   - **Steep slope (`0 < n.y < cos(maxSlopeDeg)`)**: flatten the normal to `normalize(n.x, 0, n.z)` before depenetration and sliding so walking into a 60-degree incline slides horizontally instead of creeping upward.
   - **Vertical wall / corner**: remove velocity into each wall normal across up to `maxSlideIterations = 4` passes, aborting if a corner crease reverses remaining motion.
3. **Stair auto-step-up with headroom check**: When grounded movement hits a non-walkable riser, a probe capsule lifts up to `stepHeight` (stopping early at ceilings), advances over the stair lip by `max(stepLen, 0.75 * radius)` so the capsule's rounded bottom pole samples the flat tread rather than the sharp corner, casts down to confirm a walkable top within `stepHeight`, and verifies zero ceiling overlap at the landed pose.
4. **Vertical gravity & downward ground snap**: When airborne or jumping, gravity integrates downward and resolves landing contacts. When walking off a downhill crest while grounded (and not jumping), a downward cast up to `groundSnapDistance` snaps feet back onto walkable terrain so the character stays planted instead of hopping into the air.

Measured results from `main.swift` (benchmark on Apple Silicon laptop class):

| Parameter / Metric | Value | Tag | Notes |
|---|---|---|---|
| Capsule dimensions (`r`, `halfHeight`) | `0.35 m`, `0.55 m` (`1.80 m` tall) | GUESS | Humanoid starting scale |
| `maxSlopeDeg` | `45 deg` (`minWalkableNormalY = 0.707`) | GUESS | Standard walkability cutoff |
| `stepHeight` | `0.35 m` | GUESS | Climbs `0.25 m` stairs, blocks `0.55 m` ledges |
| `groundSnapDistance` | `0.30 m` | GUESS | Keeps feet glued on downhill transitions |
| Flat ground landing error | `feetY = 0.0010 m`, `grounded = true` | MEASURED | Dropped from `y = 3.0 m` over 90 ticks |
| 30-deg walkable ramp climb | `x = 10.00 m`, `feetY = 2.004 m`, `100%` grounded | MEASURED | Full climb onto `2.0 m` landing |
| 60-deg steep slope block | stopped at `x = 1.798 m`, `feetY = 0.001 m` | MEASURED | Zero upward creep over 120 ticks |
| 3 stairs (`0.25 m` each) auto-step-up | climbed to `x = 7.83 m`, `feetY = 0.751 m` | MEASURED | Blocked on `0.55 m` step and `1.95 m` low ceiling |
| Downhill crest (snap vs no-snap) | `0/46` air steps vs `41/46` air steps | MEASURED | `25 deg` downhill crest at `4.5 m/s` |
| Anti-tunneling (`25 m/s` vs `0.2 m` wall) | stopped at `x = 1.649 m` (`< 1.70 m`) | MEASURED | Wall face at `x = 2.0 m`, radius `0.35 m` |
| 10-collider 3D course x 2000 steps | `8.41 ms` (`0.0042 ms/step`) | MEASURED | Apple Silicon laptop class, `-O` build |

## Code walk-through

`CharacterController3D.swift` (`moveHorizontal`, lines 163-199) separates walkable ramps, steep non-walkable slopes, and vertical walls inside the collide-and-slide loop:

```swift
var wallNormals: [SIMD3<Float>] = []
for c in contacts {
    if c.normal.y >= config.minWalkableNormalY {
        let liftY = (c.penetration + config.skinWidth * 0.25) / max(config.minWalkableNormalY, c.normal.y)
        capsule.center.y += liftY
        groundNormal = c.normal
    } else if c.normal.y > 0.01 {
        // Steep non-walkable slope: push strictly horizontally so character cannot climb it.
        hitNonWalkable = true
        let horizN = simd_normalize(SIMD3<Float>(c.normal.x, 0, c.normal.z))
        let denom = max(0.25, simd_dot(c.normal, horizN))
        capsule.center += horizN * (c.penetration / denom + config.skinWidth * 0.25)
        wallNormals.append(horizN)
    } else {
        hitNonWalkable = true
        capsule.center += c.normal * (c.penetration + config.skinWidth * 0.25)
        wallNormals.append(c.normal)
    }
}

if wallNormals.isEmpty {
    stepDisp = .zero
    break
}

var slideDisp = stepDisp
for wn in wallNormals {
    let into = simd_dot(slideDisp, wn)
    if into < 0 { slideDisp -= wn * into }
}
if simd_dot(slideDisp, remaining) <= 0 {
    stepDisp = .zero
    break
}
```

- Dividing `penetration` by `dot(c.normal, horizN)` pushes the capsule completely out of a 60-degree slope purely along the XZ plane, preventing the classic "skyrim-climb" bug where walking repeatedly into a steep face creeps upward.
- Checking `dot(slideDisp, remaining) <= 0` breaks cleanly out of acute or 90-degree corners instead of oscillating back and forth between the two walls.

## Pitfalls

1. **Letting rounded capsule corners reject valid stairs.** When a capsule of radius `0.35 m` steps only `0.075 m` onto a sharp stair edge, the bottom hemisphere hits the riser corner at a steep angle (`n.y < 0.707`), falsely failing the walkability test. Advance a lookahead probe by `~0.75 * radius` to verify the flat tread, then move the capsule only by the frame's actual horizontal step.
2. **Projecting movement onto the 3D normal of a steep slope.** Sliding against `n = (-0.866, 0.5, 0)` has a positive `+Y` component that pushes the player up a 60-degree cliff. Flatten steep non-walkable normals to XZ before sliding and depenetrating.
3. **Applying ground snap on the jump frame.** If `enableGroundSnap` runs when `jump == true`, the downward cast immediately snaps the player back to the floor on frame 1. Clear `wasGrounded` and bypass ground snap whenever a jump impulse fires.
4. **Skipping headroom checks during auto-step-up.** Lifting the capsule onto a stair without checking ceilings clips the player's head into overhangs or low doorways. Always probe upward incrementally and verify penetration-free clearance at the landed pose.
5. **Single-step movement at sprint speeds.** At `25 m/s` and `60 Hz`, one tick moves `0.417 m`, skipping clean past a `0.20 m` wall. Substep whenever displacement exceeds `~0.35 * radius`.

## How we test it

Compile and run the 12 self-contained checks:

```bash
swiftc -O -swift-version 5 CharacterController3D.swift main.swift -o /tmp/t_char3d && /tmp/t_char3d && rm -f /tmp/t_char3d
```

To regenerate the cross-section plot from live Swift trajectories (`--dump`):

```bash
python3 -B render.py
```

The 12 checks verify: (1) flat ground landing accuracy, (2) 30-deg walkable ramp smooth ascent and 100% grounding, (3) 60-deg steep slope blocking climb with zero upward creep, (4) stair auto-step-up across three `0.25 m` steps, (5) blocking a `0.55 m` step taller than `stepHeight`, (6) blocking step-up under a low `1.95 m` ceiling, (7) ground snap keeping `0/46` airborne steps over a 25-deg downhill crest, (8) no-snap control floating off the same crest (`41/46` airborne steps), (9) 90-deg corner slide without snagging or tunneling, (10) anti-tunneling at `25 m/s` against a `0.2 m` thin wall, (11) jump breaking ground snap to expected apex height, and (12) bit-identical determinism across repeated obstacle-course runs.

## Try this

1. Lower `maxSlopeDeg` in `ControllerConfig` from `45.0` to `25.0`, re-run `main.swift`, and verify that the 30-deg ramp is now blocked like a steep wall.
2. Increase horizontal walk speed in `runCourse` from `4.5 m/s` to `8.0 m/s` and see what `groundSnapDistance` is needed to stay 100% planted over the 25-deg downhill crest.
3. Add a moving platform delta (`platformDelta: SIMD3<Float>`) applied before `moveHorizontal` so the character rides translating elevators without slipping off.
