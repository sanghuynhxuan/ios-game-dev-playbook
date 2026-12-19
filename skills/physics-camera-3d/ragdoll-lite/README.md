# Ragdoll-Lite (Verlet Integration and Iterative Constraints)

![Verlet Ragdoll-Lite Collapse Sequence](media/ragdoll.png)

## What it is

A lightweight, dependency-free Swift (`simd`) Verlet particle ragdoll engine modeling a 7-node articulated stick figure (`head`, `chest`, `pelvis`, `leftHand`, `rightHand`, `leftFoot`, `rightFoot`). It combines implicit-velocity Verlet integration, iterative Gauss-Seidel distance constraints, pin constraints, angular bend resistance to prevent spine/limb collapse, and ground-plane bounce with Coulomb surface friction.

## When to use / when not

**Use it when:**
- Adding punchy knockback collapses, hanging ropes/chains, cape/hair physics, or stylized stick-figure ragdolls without integrating a full rigid-body solver.
- You want guaranteed position-based stability (no joint explosion on heavy impacts) and fast microsecond-scale simulation per character.
- You need deterministic replays for kill-cams, networked lockstep, or automated physics regression tests.

**Do not use it when:**
- You need exact 3D capsule-on-capsule self-collision, full 6-DOF anatomical ball-and-socket twist limits (shoulder/hip swing-twist cones), or stacking rigid bodies with static friction resting on top of each other.
- Variable frame rates fluctuate wildly without a fixed-timestep accumulator; Verlet's implicit velocity `pos - prevPos` assumes constant `dt` across steps (rescale `prevPosition` if `dt` ever changes).

## How it works

### 1. Verlet integration and velocity impulses

Instead of storing velocity explicitly, each particle keeps `(position, prevPosition, invMass)`:
`vel = (position - prevPosition) * exp(-linearDrag * dt)`
`prevPosition = position`
`position = position + vel + gravity * dt^2`

Applying an instantaneous hit impulse `deltaVelocity` shifts `prevPosition -= deltaVelocity * dt` so the next integration step launches that node cleanly. In free-fall over `0.5 s` (`dt = 1/120 s`), a single particle lands at `y = 18.7539 m` vs the analytic `18.7738 m` (`0.0198 m` error).

### 2. Iterative Gauss-Seidel constraint projection

Each step runs `solverIterations` (`12`) sweeps over:
1. **Pin constraints:** Clamp static anchor nodes directly to `target`.
2. **Bend resistance:** For every triplet `(a, pivot, c)` (spine `head-chest-pelvis` min `115 deg`, shoulder spread min `45 deg`, hip spread min `25 deg`), when the interior angle drops below `minAngleRad`, compute the minimum chord length via the law of cosines and push `a` and `c` apart weighted by `invMass`. Under a harsh downward head hit, bend resistance keeps minimum spine angle at `112.6 deg` vs `21.3 deg` without bend constraints.
3. **Floor clamp and distance constraints:** Running distance constraints *last* inside each iteration ensures bone lengths stay tight. Across a `7.5 m/s` head impact collapse, worst-case stretch across all 6 bones stays at `0.0955%` (well below `0.5%`), and scaling iterations from `2` to `16` cuts peak stretch error by `10x` (`0.667%` down to `0.0635%`).

### 3. Ground bounce and Coulomb surface friction

Because the constraint loop clamps penetrating nodes onto `floorY + radius`, we snapshot each particle's unconstrained pre-clamp velocity right after Verlet integration so impact speed `vn` is preserved accurately for bounce restitution. On contact:
- If `vn < -bounceSleepSpeed` and `restitution > 0`, reflect `newVn = -vn * restitution` (`e = 0.6` rebounds a `2.0 m` drop to `0.76 m`, vs `0.05 m` at `e = 0.0`).
- Otherwise clamp `newVn = 0` and apply Coulomb friction capped at `mu * normalImpulse` to tangential velocity `vt`. A puck sliding at `4.0 m/s` on `mu = 0.6` comes to an exact stop (`0.00e+00 m/s`) after `1.376 m`, matching the analytic stopping distance `v^2 / (2 * mu * g) = 1.359 m`.

| Parameter / Metric | Value | Kind | Notes |
| --- | --- | --- | --- |
| Fixed timestep `dt` | `1 / 120 s` | GUESS | Keeps bone stretch tiny and floor impacts crisp |
| `solverIterations` | `12` | GUESS | Sweet spot between stiffness and CPU cost |
| `restitution` / `friction` (`mu`) | `0.22` / `0.65` | GUESS | Dull body thud with realistic floor slide arrest |
| Spine `minAngleRad` / stiffness | `115 deg` / `0.45` | GUESS | Prevents torso folding in half on impact |
| Worst bone stretch error (`12 iters`) | `0.0955%` | MEASURED | All 6 stick-figure bones under `7.5 m/s` impact |
| Stretch error scaling (`2` vs `16 iters`) | `0.667%` vs `0.0635%` | MEASURED | `10.5x` reduction in peak bone stretch |
| Coulomb slide stop (`v0 = 4 m/s`, `mu = 0.6`) | `1.376 m` (`0.00e+00 m/s`) | MEASURED | Analytic `v^2 / (2 * mu * g) = 1.359 m` |
| Impulse wave down spine (`+8 m/s` head) | Chest `2.09 m/s` (@ step 13) -> Pelvis `3.23 m/s` (@ step 48) | MEASURED | Whiplash momentum transfer along articulated bones |
| Settling kinetic energy (`t = 0 -> 2.5 s`) | `106.3 J` -> `0.0000 J` | MEASURED | Clean full rest on `y = 0`, CoM `(0.35, 0.06) m` |
| Throughput (`7` nodes, `12 iters`) | `1.20 us/step` | MEASURED | 50k steps, Swift `-O`, Apple Silicon laptop class |

## Code walk-through

The constraint projection ordering and Coulomb floor contact resolver in `RagdollLite.swift`:

```swift
// Record unconstrained post-Verlet velocity before floor clamping inside the solver
for i in 0..<particles.count where particles[i].invMass > 0 {
    let pos = particles[i].position
    let vel = (pos - particles[i].prevPosition) * damp
    particles[i].prevPosition = pos
    let nextPos = pos + vel + config.gravity * dt2
    particles[i].position = nextPos
    preFloorVel[i] = (nextPos - pos) / dt
}

for _ in 0..<max(1, config.solverIterations) {
    // 1) Pins, 2) Bend resistance, 3) Floor clamp, 4) Distance constraints last
    for c in distanceConstraints {
        let wA = particles[c.a].invMass, wB = particles[c.b].invMass
        let wSum = wA + wB
        if wSum <= 1e-8 { continue }
        let delta = particles[c.b].position - particles[c.a].position
        let dist = simd_length(delta)
        if dist < 1e-6 { continue }
        let corr = delta * ((dist - c.restLength) / dist) * c.stiffness
        particles[c.a].position += corr * (wA / wSum)
        particles[c.b].position -= corr * (wB / wSum)
    }
}

// Ground bounce + Coulomb friction using preserved impact normal velocity
if p.y <= minY + 1e-4 {
    particles[i].position.y = minY
    let vn = min(preFloorVel[i].y, postVel.y)
    let newVn = (vn < -config.bounceSleepSpeed && config.restitution > 0) ? (-vn * config.restitution) : 0.0
    let normalImpulse = (newVn > 0) ? (newVn - vn) : max(0.0, -vn)
    let vt = SIMD3<Float>(postVel.x, 0, postVel.z)
    let vtSpeed = simd_length(vt)
    let maxFriction = config.friction * normalImpulse
    let newVt = (vtSpeed <= maxFriction || vtSpeed < 1e-5) ? .zero : vt * ((vtSpeed - maxFriction) / vtSpeed)
    particles[i].prevPosition = particles[i].position - SIMD3<Float>(newVt.x, newVn, newVt.z) * dt
}
```

Putting distance constraints at the end of each Gauss-Seidel pass prevents bend pushes and floor clamps from leaving stretched bones on the final iteration.

## Pitfalls

- **Computing impact velocity after floor clamping:** If you clamp `pos.y = minY` during constraint projection and then calculate `vel = (pos - prevPos) / dt`, you erase most of the downward impact velocity and restitution stops bouncing. Snapshot `preFloorVel` right after the Verlet position update.
- **Double-counting gravity in Coulomb `normalImpulse`:** For a particle resting on the floor, `preFloorVel.y` already equals `gravity.y * dt`. Adding an extra `g * dt` doubles the normal impulse and halves sliding stopping distances.
- **Changing `dt` between frames without rescaling `prevPosition`:** Because Verlet encodes velocity as `(pos - prevPos) / dt`, switching `dt` from `1/60` to `1/120` instantaneously doubles every particle's kinetic energy unless you run a fixed-timestep accumulator or rescale `prevPos = pos - (pos - prevPos) * (dtNew / dtOld)`.
- **Infinite micro-bouncing on the floor:** Without `bounceSleepSpeed` (`0.35 m/s`), tiny floor rebounds never terminate and keep the ragdoll jittering forever. Zero out `newVn` below the sleep threshold so kinetic energy decays cleanly to `0.0000 J`.
- **Running bend constraints after distance constraints:** Pushing nodes apart for angular limits after the final distance projection leaves visible bone stretching (`> 0.5%`). Always solve soft angular limits before hard bone lengths in each iteration.

## How we test it

Compile and run the standalone Swift test suite:

```bash
swiftc -O -swift-version 5 RagdollLite.swift main.swift -o /tmp/t_ragdoll && /tmp/t_ragdoll && rm -f /tmp/t_ragdoll
```

To regenerate the 5-timestamp collapse sequence from the compiled Swift `--dump` output:

```bash
python3 -B render.py
```

The test harness runs 12 distinct `check(...)` assertions verifying: free-fall accuracy vs `y0 - 0.5 * g * t^2`, pinned pendulum stability, `< 0.5%` worst-case bone stretch under impact, zero floor penetration, Coulomb friction stopping distance and full rest, restitution rebound vs dead drop, spine bend-resistance protection, momentum wave propagation from head to chest to pelvis, error reduction with higher iteration counts, kinetic energy decay to zero, settled center-of-mass sanity, and bit-identical determinism plus 50k-step throughput.

## Try this

1. **Pin a hand to a ceiling hook:** Add `PinConstraint(index: 3, target: SIMD3<Float>(-0.46, 1.9, 0))` in `dumpVisualData()`, set `particles[3].invMass = 0`, re-run `python3 -B render.py`, and watch the stick figure dangle and swing after taking the head hit.
2. **Add knee and elbow joints (11-node ragdoll):** Split both arms and both legs with mid-joint particles (`leftElbow`, `rightElbow`, `leftKnee`, `rightKnee`) and add `BendConstraint` limits (`minAngleRad = 35 deg`), then check how many solver iterations are needed to keep `maxBoneLengthErrorPercent() < 0.5%`.
3. **Compare bouncy vs heavy ragdolls:** Raise `restitution` from `0.22` to `0.70` and lower `friction` to `0.20` in `dumpVisualData()`, re-render `media/ragdoll.png`, and compare kinetic energy at `t = 0.60 s` and `t = 1.00 s`.
