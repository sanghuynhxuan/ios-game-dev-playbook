# CPU Particle System (Zero-Allocation Pool)

![CPU Particle System](media/particles.png)

## What it is

A fixed-capacity, zero-allocation CPU particle simulator written in dependency-free Swift (`Foundation` + `simd`). Active particles occupy a dense contiguous prefix `0..<activeCount` inside a preallocated `[Particle]` array, using O(1) swap-remove on expiry so gameplay loops never allocate, compact via shifting, or trigger reference-counting churn. It includes three emitter geometries (point burst, directional cone, circular ring), deterministic `SplitMix64` RNG variation, piecewise-linear size and RGBA lifetime curves, gravity, unconditionally stable quadratic drag, sinusoidal wind turbulence, and non-recursive death sub-emitters.

## When to use / when not

Use this when you need:
- Hundreds to ~10,000 gameplay particles (sparks, hit bursts, campfire embers, shockwave rings, footsteps) with deterministic replay and zero frame-time spikes.
- Tight CPU gameplay coupling (spawning death sub-bursts, querying particle bounds, or synchronizing audio triggers on burst).
- Simple upload of the dense `particles[0..<activeCount]` slice into a Metal instance buffer each frame.

Do not use this when:
- You need 100,000+ ambient particles (snowstorms, GPU fluid mist, galaxy dust) where GPU compute integration and indirect draw calls avoid CPU-to-GPU upload bandwidth.
- Particles require complex per-particle mesh collisions against arbitrary triangle soups (use depth-buffer screen-space collisions on GPU or a dedicated physics query budget).
- Strict painter's-algorithm back-to-front sorting is required every frame without extra work (swap-remove reorders slots; additive blending is order-independent, whereas alpha-blended smoke needs a separate index sort pass).

## How it works

1. **Dense contiguous pool + O(1) swap-remove**: The pool is allocated once at `init(capacity:)`. Emitting writes directly to `particles[activeCount]` and increments `activeCount`, clamping to `capacity` so oversized bursts never allocate or crash. When `particles[i]` expires (`age >= lifetime`), the last active particle `particles[activeCount - 1]` moves into slot `i`, `activeCount` decrements by 1, and index `i` is re-evaluated without advancing. Live particles stay densely packed at `0..<activeCount` for sequential cache-friendly iteration and direct vertex/instance buffer memcpy.
2. **Deterministic emitter shapes**: A local `SplitMix64` instance drives all variation with zero global state. `.cone` uses uniform solid-angle spherical-cap sampling (`cosTheta in [cos(halfAngle), 1]`) around an orthonormal basis so particles never bunch at the pole. `.ring` builds an orthonormal plane perpendicular to `normal` and spawns at exact `radius` with outward radial velocity.
3. **Forces and unconditionally stable quadratic drag**: Each step integrates `vel += (gravity + windCurl(pos, time)) * dt`, then applies closed-form implicit quadratic drag: `vel *= 1 / (1 + k * |vel| * dt)`. Unlike explicit Euler (`vel -= k * |vel| * vel * dt`), the implicit update strictly shrinks speed toward zero and never reverses direction even under extreme drag (`k = 10`) and huge `dt` (`0.25 s`).
4. **Curves and death sub-emitters**: Normalized age `t = age / lifetime` evaluates piecewise-linear `FloatCurve` (size) and `ColorCurve` (RGBA). When a primary particle (`isChild == false`) expires and `deathSubEmitter` is configured, child sparks append at the tail (`activeCount`) with `isChild = true` so they integrate on subsequent frames and never recurse infinitely.

### Tuning & measured profile (Apple Silicon laptop class)

| Parameter / Metric | Value | Tag | Notes |
| --- | --- | --- | --- |
| `capacity` | `256` to `10,000` | GUESS | Size once per effect budget; 64 bytes/particle (~640 KB at 10k) |
| `quadraticDrag` (`k`) | `0.25` to `1.5` | GUESS | `0.3` for sparks, `1.1+` for snappy shockwave rings |
| `turbulenceStrength` | `0.5` to `2.5` | GUESS | Sinusoidal curl-like lateral drift for fire/embers |
| Ring radius / plane error | `4.8e-7` / `1.8e-7` | MEASURED | Verified across 256 spawned ring particles in `main.swift` |
| Extreme drag decay (`v0=50, k=10, dt=0.25` x20) | `50.0 -> 0.0200` | MEASURED | Strictly positive, zero sign reversal |
| 10,000 particles x 60 frames (gravity + drag + curl) | `1.567 ms/frame` (`156.7 ns/particle`) | MEASURED | Single-threaded Swift `-O`, Apple Silicon laptop class |

## Code walk-through

The core simulation loop in `ParticleSystem.swift` handles O(1) swap-remove compaction, non-recursive sub-emitter bursts, and unconditionally stable quadratic drag in a single linear pass:

```swift
var i = 0
var end = activeCount
while i < end {
    var p = particles[i]
    p.age += dt
    if p.age >= p.lifetime {
        let deathPos = p.position
        let wasChild = p.isChild
        let parentBaseSize = p.baseSize
        let lastIdx = activeCount - 1
        if i < lastIdx { particles[i] = particles[lastIdx] }
        activeCount -= 1
        totalExpired += 1
        if lastIdx >= end && i < end - 1 {
            let newlyMovedChild = particles[i]
            particles[i] = particles[end - 1]
            particles[end - 1] = newlyMovedChild
        }
        end -= 1
        if !wasChild, let sub = subCfg, sub.count > 0 {
            spawnSubBurst(at: deathPos, parentBaseSize: parentBaseSize, sub: sub)
        }
        continue
    }
    var vel = p.velocity + gravity * dt
    if drag > 0 {
        let speed = simd_length(vel)
        if speed > 1e-6 {
            vel *= 1.0 / (1.0 + drag * speed * dt)
        }
    }
    p.velocity = vel
    p.position += vel * dt
    let t = p.normalizedAge
    p.size = p.baseSize * config.sizeOverLife.evaluate(t)
    p.color = config.colorOverLife.evaluate(t)
    particles[i] = p
    i += 1
}
```

Separating `end` (original live count for this tick) from `activeCount` (which grows when sub-emitters append children) ensures freshly spawned sparks are neither skipped nor double-integrated on the frame they are born.

## Pitfalls

- **Explicit Euler quadratic drag explosions**: Computing `v -= k * |v| * v * dt` flips velocity backward and diverges to `Infinity` whenever `k * |v| * dt > 1` (for example after a GC pause or lag spike). Always use the implicit update `v /= (1 + k * |v| * dt)`.
- **Advancing the loop index after swap-remove**: Incrementing `i` right after moving `particles[activeCount - 1]` into slot `i` skips updating the swapped particle for that frame and can let expired particles survive an extra tick. Always `continue` without incrementing `i`.
- **Recursive sub-emitter storms**: Allowing child particles spawned on death to also trigger `deathSubEmitter` fills the pool exponentially until every slot is saturated forever. Tag children with `isChild = true` (or a decrementing `depth` counter) to bound recursion strictly.
- **Using `remove(at:)` on a Swift `Array`**: Calling `Array.remove(at:)` shifts O(N) trailing elements on every particle death, turning a 5,000-particle burst expiry into O(N^2) frame stutters. Swap-remove keeps expiry strictly O(1).
- **Alpha sorting broken by swap-remove**: Because swap-remove reorders live particles, non-additive alpha-blended smoke can pop in depth order when older particles die. Use additive or premultiplied-soft blending when possible, or sort a lightweight `[UInt32]` index buffer by camera Z right before drawing.

## How we test it

Compile and run the standalone Swift test suite and 10,000-particle throughput benchmark:

```sh
swiftc -O -swift-version 5 ParticleSystem.swift main.swift -o /tmp/t_particles && /tmp/t_particles && rm -f /tmp/t_particles
```

The test harness runs 12 checks verifying: capacity clamping on oversized bursts, zero dead holes after O(1) swap-remove compaction, strict directional cone angle bounds, exact ring spawn radius and plane alignment, full expiry back to `activeCount == 0`, exact scalar size and RGBA color keyframe interpolation, downward gravity acceleration, sign-preserving quadratic drag under extreme `dt`, lateral wind turbulence deflection, non-recursive death sub-emitter bursts, and bit-for-bit determinism across identical seeds.

To regenerate the visual diagram from the Swift `--dump` output:

```sh
python3 -B render.py
```

## Try this

1. **Compare drag profiles**: In `main.swift`, adjust `quadraticDrag` in `ringCfg` from `1.15` to `0.05` and `3.5`, run `python3 -B render.py`, and see how high drag creates a tight snappy shockwave wall while low drag disperses the ring evenly.
2. **Switch from fire buoyancy to heavy sparks**: In `flameCfg`, flip `gravity` from `(0, +1.6, 0)` to `(0, -9.81, 0)` and lower `turbulenceStrength` to `0.2` to turn the rising cone flame into a fountain of falling welding sparks.
3. **Profile cache layout**: Increase `cap` in the `main.swift` benchmark from `10_000` to `25_000` and disable `turbulenceStrength = 0` vs `1.5` to measure how much of the per-particle `156.7 ns` cost comes from trigonometric `sin`/`cos` calls versus memory bandwidth.
