# Rigid Body 2D Impulses

![Bounce trajectories for e=0.0, 0.50, 0.85 and 4-box vertical stack stability over 120 steps](media/impulses.png)

## What it is

A minimal 2D rigid-body physics solver supporting circles and axis-aligned bounding boxes (AABBs) with mass and inverse mass (`invMass = 0` for static geometry), analytic contact manifolds (unit normal and penetration depth), a sequential impulse velocity solver with restitution and a resting-contact velocity threshold, Coulomb static and dynamic friction, and slop-based positional projection so stacked boxes stay solid instead of sinking.

## When to use / when not

Use this when you need lightweight, deterministic 2D physics for platformer crates, top-down billiards, falling debris, or puzzle blocks without pulling in a full engine like Box2D. Do not use it as-is when you need rotating polygons, continuous collision detection (CCD) for ultra-fast bullets, or hundreds of tightly coupled ragdolls (those require angular inertia tensors, swept TOI solvers, and warm-started constraint caches).

## How it works

Each fixed step `dt` runs five stages in order:

1. **Velocity integration (semi-implicit Euler)**: For every dynamic body (`invMass > 0`), `v += (gravity + force * invMass) * dt`, then clear `force`.
2. **Narrowphase contact detection**: Pairwise Circle-Circle, AABB-AABB, and Circle-AABB checks emit a `ContactManifold` with unit normal `n` (pointing from A to B) and penetration depth `pen`. A tiny `1e-4 m` touch skin catches resting contacts before position integration.
3. **Sequential impulse velocity solver** (`iterations` passes):
   - Normal closing speed: `vn = dot(vB - vA, n)`. Skip separating pairs (`vn > 0`).
   - Restitution: `e = min(eA, eB)` on pass 0, forced to `0` when `-vn < restitutionThreshold` so resting bodies never micro-bounce.
   - Normal impulse magnitude: `j = -(1 + e) * vn / (invMassA + invMassB)`. Apply `-n * j * invMassA` to `vA` and `+n * j * invMassB` to `vB`.
   - Coulomb friction: compute tangent `t = normalize(rv - n * dot(rv, n))` and `jt = -dot(rv, t) / (invMassA + invMassB)`. Combine friction via geometric mean (`mu_s = sqrt(mu_sA * mu_sB)`, `mu_d = sqrt(mu_dA * mu_dB)`). If `|jt| <= j * mu_s`, apply static impulse `t * jt` (canceling slip completely); otherwise clamp to `sign(jt) * j * mu_d * t`.
4. **Position integration**: `p += v * dt` using the solved velocities so static friction produces zero creep.
5. **Slop-based positional correction**: Re-measure overlaps after integration. Only penetration above `penetrationSlop` is pushed out proportionally to inverse mass (`excess * correctionPercent / invMassSum`), fixing sink without injecting phantom rebound energy.

Measured results from `main.swift` (benchmark on Apple Silicon laptop class):

| Parameter / Metric | Value | Tag | Notes |
|---|---|---|---|
| `iterations` | `10 to 14` | GUESS | Starting range; 14 keeps 4-box stacks solid at 60 Hz |
| `restitutionThreshold` | `1.0 m/s` | GUESS | Kills micro-bounce jitter on resting contacts |
| `penetrationSlop` | `0.005 m` | GUESS | Small overlap buffer preventing positional oscillation |
| `correctionPercent` | `0.45` | GUESS | Fraction of excess overlap projected per pass (`3 to 4` passes) |
| Elastic momentum / KE drift | `dp = 0.00e+00`, `dKE = 1.42e-14` | MEASURED | Head-on `2 kg` vs `3 kg` circle collision (`e = 1.0`) |
| `e = 0.85` first rebound peak | `3.041 m` (analytic `2.973 m`, `2.27%` err) | MEASURED | Dropped from `y = 4.0 m`, radius `0.3 m` at `120 Hz` |
| Sliding box stop distance (`mu_d = 0.4`) | `3.144 m` (analytic `3.186 m`) | MEASURED | Initial `vx = 5.0 m/s`, final `|vx| = 0.00e+00` |
| Static friction creep under `3.0 N` push | `0.0000 m` over 60 steps | MEASURED | Threshold `mu_s * m * g = 5.886 N` |
| 4-box stack top height after 120 steps | `3.9774 m` vs `4.000 m` (`0.566%` drift) | MEASURED | Max penetration `0.0060 m`; naive 1-iter error is `1.5641 m` |
| 20-body world x 1000 steps (10 iters) | `8.72 ms` (`0.009 ms/step`) | MEASURED | Apple Silicon laptop class, `-O` build |

## Code walk-through

`RigidBody2D.swift` (`resolveVelocity`, lines 171-212) computes the normal impulse and Coulomb friction cone for one contact pair:

```swift
let rv = b.velocity - a.velocity
let velAlongNormal = dot(rv, m.normal)
if velAlongNormal > 0 { return }

var e = applyRestitution ? min(a.restitution, b.restitution) : 0.0
if -velAlongNormal < config.restitutionThreshold {
    e = 0.0
}

let j = -(1.0 + e) * velAlongNormal / invMassSum
let impulse = m.normal * j
a.velocity -= impulse * a.invMass
b.velocity += impulse * b.invMass

let rvAfter = b.velocity - a.velocity
let tangentRaw = rvAfter - m.normal * dot(rvAfter, m.normal)
let tangentLenSq = tangentRaw.lengthSq
if tangentLenSq > 1e-12 {
    let tangent = tangentRaw * (1.0 / sqrt(tangentLenSq))
    let jt = -dot(rvAfter, tangent) / invMassSum
    let muStatic = sqrt(a.staticFriction * b.staticFriction)
    let muDynamic = sqrt(a.dynamicFriction * b.dynamicFriction)

    let frictionImpulse: Vec2
    if abs(jt) <= j * muStatic {
        frictionImpulse = tangent * jt
    } else {
        let sign = jt < 0 ? -1.0 : 1.0
        frictionImpulse = tangent * (sign * j * muDynamic)
    }
    a.velocity -= frictionImpulse * a.invMass
    b.velocity += frictionImpulse * b.invMass
}
```

- Restitution is only applied on iteration `0` (`applyRestitution: iter == 0`); later Gauss-Seidel iterations enforce non-penetration (`e = 0`) so stacked contacts do not bounce off each other during iterative relaxation.
- Recomputing `rvAfter` after the normal impulse ensures the tangent vector is strictly orthogonal to `m.normal` even when `vA` and `vB` just changed.
- Preserving `sign` of `jt` in the dynamic branch guarantees friction always opposes sliding motion.

## Pitfalls

1. **Integrating positions before solving velocity impulses.** If you run `p += v * dt` before impulses, a static-friction box under a small push creeps by `(F / m) * dt^2` every frame even though friction zeroes `vx` afterward. Always solve velocities first, then integrate positions.
2. **Omitting a restitution velocity threshold.** Gravity adds `-g * dt` (~`0.16 m/s` at 60 Hz) every frame. Without `restitutionThreshold`, a bouncy ball resting on a floor bounces endlessly on gravity's tiny per-step velocity.
3. **Zero positional slop (`penetrationSlop = 0`).** Projecting out `100%` of every sub-millimeter overlap causes contacts to lose touch on the next frame, breaking contact persistence and making stacks jitter.
4. **Solving stacking contacts in a single iteration.** A 4-box tower needs impulses to propagate from the floor up through every box and back down. At 1 iteration, upper boxes sink right through lower ones (`1.564 m` error in our test).
5. **Forgetting the circle-center-inside-AABB branch.** When a fast circle's center lands inside an AABB, `rel - clamped` is `(0, 0)`, so normalizing produces `NaN`. Handle the interior case by pushing out along the nearest box face.

## How we test it

Compile and run the 12 self-contained assertions:

```bash
swiftc -O -swift-version 5 RigidBody2D.swift main.swift -o /tmp/t_rigid && /tmp/t_rigid && rm -f /tmp/t_rigid
```

To regenerate the chart from live Swift simulation data (`--dump`):

```bash
python3 -B render.py
```

The 12 checks verify: (1) elastic momentum and kinetic energy conservation, (2) perfectly inelastic center-of-mass velocity, (3) `e = 0.85` rebound peak height against `e^2 * h`, (4) restitution threshold eliminating micro-bounce vs no-threshold control, (5) Coulomb dynamic friction stopping distance, (6) static friction zero creep under sub-threshold force, (7) 4-box stack stability (`< 1%` drift over 120 steps), (8) stable solver beating naive 1-iter no-correction solver, (9) heavy-vs-light `100:1` impulse velocity ratio, (10) infinite-mass static floor immovability, (11) deep circle-inside-AABB resolution without `NaN`, and (12) bit-identical determinism across repeated runs.

## Try this

1. Lower `iterations` in `simulateStack` from `14` down to `4`, `2`, and `1`, and record how top-box drift scales with iteration count.
2. Add a 6-box stack with a `10 kg` heavy crate on top of three `1 kg` crates and observe how large mass ratios stress sequential impulses (hint: try raising `iterations` to `30` or sub-stepping `dt / 2`).
3. Set `restitutionThreshold = 0.0` in `simulateBounce(restitution: 0.85)` and extend `duration` to `10.0 s` to watch micro-bounce jitter prevent the ball from ever settling.
