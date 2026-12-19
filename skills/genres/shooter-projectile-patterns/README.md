# Shooter Projectile Patterns

![Four bullet-hell projectile patterns with player hitbox safety circles](media/bullet-patterns.png)

## What it is

A zero-allocation bullet-hell projectile engine built on Swift `simd` (`SIMD2<Float>`). It combines a fixed-capacity swap-remove bullet pool, five classic geometric emitters (radial ring, multi-arm rotating spiral, aimed fan spread, sine-wave ribbon, and polar rose/petal burst), deterministic fixed-timestep updates with automatic bounds recycling, and a dodge-corridor fairness analyzer.

## When to use / when not

Use this pattern for top-down shmups, bullet-hell boss encounters, twin-stick shooters, and action roguelikes where hundreds or thousands of projectiles animate at 60 to 120 Hz and designers must verify that every volley leaves a dodgeable corridor for the player's hitbox.

Do not use it when:
- projectiles need complex multi-bounce physics, soft-body deformation, or rigid-body torque: use a dedicated physics world instead;
- bullets carry large heterogeneous scripting graphs per projectile: split lightweight visual bullets into a dense struct pool and reserve heavy objects for missiles or homing drones;
- collision geometry relies on concave sweeping lasers rather than circular discs: add capsule/segment intersection alongside point-circle pool stepping.

## How it works

1. **Compact swap-remove bullet pool (`BulletPool`)**: `storage` is allocated once at `capacity`. All live bullets sit contiguously in `storage[0..<activeCount]`. Spawning writes directly into `storage[activeCount]` and increments `activeCount` (counting overflow in `droppedCount` rather than growing memory). When a bullet exits `ArenaBounds` or hits `maxAge`, slot `i` is overwritten with `storage[activeCount - 1]` and `activeCount` decrements in O(1) time.
2. **Five parametric emitters**:
   - **Radial ring**: `angle_i = baseAngle + (2 * pi / N) * i`.
   - **Multi-arm spiral**: `angle_{k} = baseAngle + angularVelocity * time + (2 * pi / arms) * k`.
   - **Aimed fan spread**: centers `aimAngle = atan2(target.y - origin.y, target.x - origin.x)` across `[-totalArc/2, +totalArc/2]`, placing the middle bullet dead-center on the player when `count` is odd.
   - **Sine-wave ribbon**: evaluates exact closed-form position `origin + forward * speed * age + perp * amp * sin(freq * age + phase)` so lateral oscillation never drifts with `dt`.
   - **Rose/petal burst**: modulates radial speed by `baseSpeed + speedAmp * cos(petals * theta)` so concentric waves bloom into star-shaped petals.
3. **Dodge-corridor fairness analyzer (`DodgeCorridorAnalyzer`)**: Collects bullets crossing an annular band around the player's combat ring `ringRadius`, sorts them by polar angle `theta`, and computes every edge-to-edge gap `ringRadius * deltaTheta - r_i - r_{i+1}`. A pattern passes when `minGapWidth >= 2 * playerHitboxRadius * fairnessMultiplier`.

Tuning parameters and measured behavior (Apple Silicon laptop class, release build `-O`, `ringRadius = 160`, `bulletRadius = 6.0`, `playerHitboxRadius = 5.0`, `fairnessMultiplier = 2.0`):

| Parameter / Metric | Value | Kind | Notes |
|---|---|---|---|
| Pool capacity / fixed `dt` | `2048` slots / `1/60 s` | GUESS | Pre-allocated once; zero heap growth during play |
| Player hitbox / bullet radius | `5.0` / `6.0` units | GUESS | Typical shmup small core hitbox vs visible orb |
| Fairness clearance threshold | `2.0x` player diameter (`20.0` units) | GUESS | Ensures human reaction room between bullet edges |
| 12-bullet / 16-bullet radial ring gap | `71.78` (`7.18x`) / `50.83` (`5.08x`) | MEASURED | Fair (`YES`); generous early-phase dodge lanes |
| 24-bullet radial ring gap | `29.89` units (`2.99x` diameter) | MEASURED | Fair (`YES`); crisp mid-boss challenge |
| 36-bullet radial ring gap | `15.93` units (`1.59x` diameter) | MEASURED | Flagged (`NO`); tighter than `2.0x` safety rule |
| 90-bullet wall gap | `-0.83` units (`-0.08x`) | MEASURED | Flagged (`NO`); bullets overlap into an impossible wall |
| 2000 active bullets x 600 frames | `3.141 ms` total (`5.23 us` / frame) | MEASURED | Apple Silicon laptop class, Swift `-O`, zero allocations |

## Code walk-through

Files: `BulletPatterns.swift` (`BulletPool`, `PatternEmitter`, `DodgeCorridorAnalyzer`), `main.swift` (12 checks, `--stats`, `--dump`), `render.py` (renders `media/bullet-patterns.png`).

The zero-allocation swap-remove update loop in `BulletPatterns.swift` processes all active bullets in one tight contiguous pass:

```swift
public mutating func step(dt: Float) {
    var i = 0
    while i < activeCount {
        storage[i].age += dt
        let age = storage[i].age

        switch storage[i].motion {
        case .linear:
            storage[i].position += storage[i].velocity * dt
        case .sineRibbon:
            let dir = storage[i].forward
            let perp = SIMD2<Float>(-dir.y, dir.x)
            let phase = storage[i].lateralFreq * age + storage[i].lateralPhase
            let offset = storage[i].lateralAmp * sin(phase)
            let latVel = storage[i].lateralAmp * storage[i].lateralFreq * cos(phase)
            storage[i].position = storage[i].origin + dir * (storage[i].speed * age) + perp * offset
            storage[i].velocity = dir * storage[i].speed + perp * latVel
        }

        let outOfBounds = !bounds.contains(storage[i].position, margin: storage[i].radius)
        if outOfBounds || age >= storage[i].maxAge {
            activeCount -= 1
            if i < activeCount {
                storage[i] = storage[activeCount]
            }
        } else {
            i += 1
        }
    }
}
```

Notice that when a bullet is recycled, `i` is NOT incremented so the swapped-in tail bullet gets stepped on the same tick. Evaluating `sineRibbon` analytically from `age` guarantees identical peak amplitudes at any timestep.

## Pitfalls

- **Incrementing `i` after swap-remove**: If you use a `for i in 0..<activeCount` loop or advance `i` after copying `storage[activeCount]` into `storage[i]`, the swapped bullet skips a frame of motion and can tunnel past bounds or the player. Always use a `while i < activeCount` loop that only increments `i` when the bullet survives.
- **Integrating sine waves numerically with Euler velocity**: Adding perpendicular acceleration via Euler steps accumulates phase and amplitude error over time, widening the ribbon across long arenas. Compute `origin + forward * speed * age + perp * amp * sin(...)` directly from `age`.
- **Measuring center-to-center spacing instead of edge-to-edge gaps**: Two bullets spaced 22 units apart with radius 7 only leave `22 - 14 = 8` units of passable air, which kills a 10-unit player hitbox. Always subtract both bullet radii before comparing against player diameter.
- **Designing fairness at one radius only**: A spiral or ring that is impossible at `r = 60` near the boss opens up linearly as `2 * pi * r / N` grows. Always evaluate `DodgeCorridorAnalyzer` at the player's actual engagement distance (and clamp boss proximity).
- **Allowing `Array.append` on overflow**: Quietly growing the bullet array mid-boss-fight triggers heap reallocations and frame-time spikes on mobile. Cap at `capacity` and surface `droppedCount` in debug HUDs so designers tune pool size offline.

## How we test it

Compile and run the 12 verification checks:

```sh
swiftc -O -swift-version 5 BulletPatterns.swift main.swift -o /tmp/t_bullets && /tmp/t_bullets && rm -f /tmp/t_bullets
```

Optional stats and visualization generation:

```sh
swiftc -O -swift-version 5 BulletPatterns.swift main.swift -o /tmp/t_bullets && /tmp/t_bullets --stats && rm -f /tmp/t_bullets
python3 -B render.py
```

The 12 assertions verify: exact angular spacing and constant speed on radial rings, smooth spiral arm rotation per volley, dead-center targeting and symmetric wings on odd aimed fans, exact lateral oscillation amplitude on sine ribbons, polar petal speed maxima/minima on rose bursts, hard pool capacity enforcement with overflow tracking, clean bounds recycling back to 0 active bullets, multi-wave slot reuse with zero drops, fair-corridor approval on a 16-bullet ring, unfair-wall rejection on an overlapping 90-bullet wall, bit-for-bit multi-pattern determinism, and sub-0.5 ms frame time at 2000 active bullets.

## Try this

1. Increase the 4-arm spiral `angularVelocity` in `main.swift`'s `--dump` from `1.65` to `3.2` and regenerate `media/bullet-patterns.png`: notice how tighter curvature shrinks the radial gap between consecutive spiral arms.
2. Add a `goldenAngle` (`2.3999632 rad`) sunflower emitter inside `PatternEmitter` firing one bullet per frame and run `DodgeCorridorAnalyzer` at `ringRadius = 150` to see why phyllotaxis spirals distribute gaps evenly.
3. Lower `BulletPool.capacity` in `--stats` to `512` while emitting 2000 bullets and inspect `droppedCount` to tune safe memory budgets for 60 fps mobile scenes.
