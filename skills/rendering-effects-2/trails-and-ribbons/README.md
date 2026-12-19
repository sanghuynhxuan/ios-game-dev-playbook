# Trails and Ribbons

![Trails and Ribbons](media/trails.png)

## What it is

A fixed-capacity, ring-buffered trail and ribbon mesh generator written in dependency-free Swift (`Foundation` + `simd`). It records timed 3D anchor points from moving objects (sword tips, projectiles, tires, spell orbs), discards redundant micro-movements below a distance threshold, expires old points in FIFO ring order, and builds a camera-facing indexed triangle strip with arc-length UVs, width taper, alpha fade, and clamped corner miters ready to copy straight into a GPU vertex buffer.

## When to use / when not

Use this when you need:
- Crisp sword-slash arcs, projectile contrails, lightning ribbons, or drift marks that stay smooth across variable frame rates.
- Deterministic, allocation-free ribbon updates inside a 60-120 Hz gameplay loop.
- Camera-facing 3D strips that never collapse to zero width or explode into giant spikes on sudden direction reversals.

Do not use this when:
- You need volumetric smoke or soft cloud puffs (use instanced billboards or a particle system instead).
- A ribbon must lie flat on arbitrary uneven terrain (use projected decals or sample surface normals instead of camera-facing billboarding).
- You have thousands of long trails updating every frame on CPU (move ring storage and vertex expansion to a compute or vertex shader reading a structured buffer).

## How it works

1. **Ring-buffered anchor storage**: Anchors live in a preallocated `[TrailPoint]` array indexed by `(headIndex + logicalIndex) % capacity`. New samples are rejected if `lengthSquared(pos - newest) < minSegmentDistance^2`, avoiding degenerate zero-length segments during hit-stop or slow motion. Each `step(dt:)` increments ages and pops expired tail points from `headIndex` in O(1) without shifting memory.
2. **Camera-facing billboard side vectors with fallback**: For each segment tangent `d` and camera vector `viewDir = normalize(cameraPos - pos)`, the ribbon side direction is `side = normalize(cross(viewDir, d))`. When a trail moves directly toward or away from the camera (`length(cross(viewDir, d)) < 1e-4`), the generator switches cleanly to `cross(fallbackUp, d)` (or an orthogonal world axis if `d` is vertical), eliminating NaNs and collapsed triangles.
3. **Clamped corner miters**: At interior anchors joining segment side vectors `s0` and `s1`, the bisector is `miter = normalize(s0 + s1)` and its exact geometric scale is `1 / max(|dot(miter, s1)|, 1e-3)`. On a 170-degree hairpin turn (10-degree apex), uncapped mitering shoots out to `11.47x` the half-width. Clamping `miterScale = min(rawScale, maxMiterLimit)` holds the corner to `1.60x` (`MEASURED` in `main.swift`).
4. **Arc-length UVs, taper, and consistent winding**: Cumulative Euclidean arc length maps `u` monotonically onto `[0, 1]` from tail (`0`) to head (`1`) regardless of non-uniform point spacing, while `v` is `0` on the left edge and `1` on the right edge. Width follows `baseWidth * (tailWidthRatio + (1 - tailWidthRatio) * u^widthTaperExponent)` and alpha follows `u^alphaFadeExponent`. Each quad emits 2 counter-clockwise camera-facing triangles `(bl, tl, br)` and `(br, tl, tr)`.

### Tuning & measured profile (Apple Silicon laptop class)

| Parameter / Metric | Value | Tag | Notes |
| --- | --- | --- | --- |
| `capacity` | `64` points | GUESS | Covers ~0.4-1.0 s of fast melee swings at 60 Hz |
| `minSegmentDistance` | `0.05` units | GUESS | Prevents zero-length tangents during pauses |
| `maxLifetime` | `0.45` s | GUESS | Typical sword slash hang time |
| `maxMiterLimit` | `1.6` | GUESS | Caps corner extrusion to 1.6x half-width |
| 170-deg hairpin miter ratio (uncapped vs clamped) | `11.47x` vs `1.60x` | MEASURED | Verified in `main.swift` check 8 |
| 64-pt trail rebuild throughput (2,000 rebuilds) | `12.36 ms` (`6.18 us/trail`) | MEASURED | Single-threaded Swift `-O`, Apple Silicon laptop class |
| Vertex / triangle count for `N = 64` | `128` verts / `126` tris | MEASURED | Exact `2*N` vertices and `2*(N-1)` triangles |

## Code walk-through

The core loop in `TrailRibbon.swift` computes the arc-length parameter `u`, applies the width/alpha taper curves, and guards sharp interior turns with a clamped miter bisector before emitting the left/right vertex pair:

```swift
for i in 0..<n {
    let pt = orderedPoints[i]
    let u = invTotalLength > 0 ? min(1, max(0, arcLengths[i] * invTotalLength)) : Float(i) / Float(n - 1)
    let widthCurve = pow(u, config.widthTaperExponent)
    let widthMultiplier = config.tailWidthRatio + (1.0 - config.tailWidthRatio) * widthCurve
    let halfWidth = 0.5 * config.baseWidth * widthMultiplier * pt.widthScale
    let alpha = pow(u, config.alphaFadeExponent)

    let offsetDir: SIMD3<Float>
    var miterScale: Float = 1.0
    if i == 0 {
        offsetDir = billboardSide(dir: segDirs[0], at: pt.position)
    } else if i == n - 1 {
        offsetDir = billboardSide(dir: segDirs[n - 2], at: pt.position)
    } else {
        let s0 = billboardSide(dir: segDirs[i - 1], at: pt.position)
        var s1 = billboardSide(dir: segDirs[i], at: pt.position)
        if simd_dot(s0, s1) < -0.999 { s1 = -s1 }
        let bisector = s0 + s1
        let bLen = simd_length(bisector)
        if bLen > 1e-4 {
            let miter = bisector / bLen
            let denom = max(abs(simd_dot(miter, s1)), 1e-3)
            offsetDir = miter
            miterScale = config.clampMiter ? min(1.0 / denom, config.maxMiterLimit) : (1.0 / denom)
        } else {
            offsetDir = billboardSide(dir: tangents[i], at: pt.position)
            miterScale = config.clampMiter ? config.maxMiterLimit : 10.0
        }
    }
    let offset = offsetDir * (halfWidth * miterScale)
    mesh.vertices.append(RibbonVertex(position: pt.position - offset, uv: SIMD2<Float>(u, 0), alpha: alpha))
    mesh.vertices.append(RibbonVertex(position: pt.position + offset, uv: SIMD2<Float>(u, 1), alpha: alpha))
}
```

Reusing preallocated scratch arrays (`orderedPoints`, `arcLengths`, `segDirs`, `tangents`) and writing into an `inout RibbonMesh` keeps every frame rebuild allocation-free.

## Pitfalls

- **Uncapped miters on sudden reversals**: When an enemy dodges or a projectile bounces nearly 180 degrees, `dot(miter, s1)` approaches zero and `1 / dot` shoots vertices kilometers off-screen, causing massive screen-filling overdraw triangles. Always clamp `miterScale` (1.4 to 2.0 is a safe range).
- **Camera-parallel tangent NaNs**: When a rocket flies directly toward the camera, `cross(viewDir, tangent)` shrinks to zero. Dividing by its length produces `NaN` vertices that corrupt bounding boxes and GPU rasterizers. Always check `sideLen < 1e-4` and switch to a stable fallback axis.
- **Emitting points every frame without a distance gate**: During hit-stop, slow motion, or idle stance, emitting duplicate positions floods the ring buffer, collapses segment tangents to zero, and shrinks the visible trail to a dot. Enforce `minSegmentDistance`.
- **Index-based UVs instead of arc-length UVs**: Assigning `u = i / (N - 1)` stretches textures badly whenever emitter speed varies (fast swing followed by deceleration). Accumulate Euclidean segment lengths so scrolling noise and gradient textures move at constant world-space density.
- **Inverted triangle winding with backface culling**: Swapping `(bl, tl, br)` to `(bl, br, tl)` flips face normals away from the camera, making the entire trail disappear if backface culling is enabled. Verify `dot(cross(b - a, c - a), cameraPos - center) > 0` in unit tests.

## How we test it

Compile and run the standalone Swift test suite:

```sh
swiftc -O -swift-version 5 TrailRibbon.swift main.swift -o /tmp/t_trails && /tmp/t_trails && rm -f /tmp/t_trails
```

The test harness runs 12 checks verifying: empty/single-point zero emission, exact `2*N` vertex and `2*(N-1)` triangle counts, minimum-distance filtering, FIFO lifetime expiry across ring wrap-around, monotonic width taper and alpha fade, non-uniform arc-length UV mapping, 170-degree hairpin miter clamping (`1.60x` vs `11.47x` uncapped), view-parallel fallback with zero NaNs, consistent camera-facing triangle winding, ring overflow retention, and bit-for-bit determinism.

To regenerate the visual diagram from the Swift `--dump` output:

```sh
python3 -B render.py
```

## Try this

1. **Test corner sharpness**: In `main.swift`, change `maxMiterLimit` in `dumpJSON()` from `1.6` to `1.1` and `3.0`, re-run `python3 -B render.py`, and observe how the hairpin apex transitions from tight bevel-like clamping to a sharper point.
2. **Sculpt a curved energy blade**: In `TrailConfig`, raise `widthTaperExponent` to `2.5` and set `tailWidthRatio = 0.0` to produce a needle-thin tail with a wide luminous leading edge, then compare against `0.5` (broad ribbon that stays thick almost to the end).
3. **Simulate high-speed swing sub-sampling**: Emit 6 points along a fast 180-degree melee arc (`dt = 1/30 s`) and add Catmull-Rom spline subdivision before `emit(position:)` to see how 2x or 3x interpolated anchors eliminate faceted polygon edges without changing `TrailRibbon`.
