# SSAO Lite (Hemisphere Kernel, Range Check, and Bilateral Blur)

![SSAO Lite 2x2 Breakdown](media/ssao.png)

## What it is

A dependency-free Swift (`Foundation` + `simd`) CPU reference implementation and companion Metal shader (`ssao.metal`) for mobile-friendly Screen-Space Ambient Occlusion (SSAO). It builds a deterministic low-discrepancy hemisphere sample kernel clustered near the origin, rotates the kernel per pixel with a 4x4 tangent noise tile to convert banding into high-frequency stipple, prevents dark foreground silhouette halos using a smoothstep depth range check, and cleans up the result with a depth-aware bilateral blur that preserves sharp object edges.

Note: `ssao.metal` is a reference Metal Shading Language implementation showing the half-resolution SSAO pass and separable 1D bilateral blur and is **not compile-checked** (the Metal toolchain was not installed where this skill was written). All occlusion math, halo rejection, and edge preservation are verified by the compiled Swift reference in `SSAOLite.swift`.

## When to use / when not

Use this when you need:
- Grounded contact darkening under characters, props, and interior 90-degree room corners without baking static lightmaps.
- A predictable, low-tap (8-tap half-resolution) ambient occlusion pass that fits inside a 60 fps mobile Apple Silicon TBDR frame budget.
- Dynamic destructible or moving scenes where prebaked AO breaks immediately.

Do not use this when:
- Your art style is flat-lit cel/arcade 2D-in-3D where contact blob shadows under feet already communicate grounding more cleanly and cheaply.
- You need physically accurate wide-radius bounce occlusion or multi-bounce indirect lighting (use GTAO with bent normals, distance-field AO, or baked lightmaps).
- Your target device is already fragment-bandwidth bound on a full-resolution depth prepass and cannot afford an extra half-res depth downsample + blur pass.

## How it works

1. **Low-discrepancy hemisphere kernel with quadratic clustering**: Rather than random uniform sphere samples that waste half their taps inside the solid surface, `buildHemisphereKernel(count:)` uses a base-2 Halton sequence for `z in [0.15, 1.0]` and golden-angle azimuth steps so every sample lies strictly in the front hemisphere (`z > 0`). Applying a quadratic radius scale `lerp(0.1, 1.0, (i / N)^2)` concentrates `11` of `16` samples in the inner half-radius (`len < 0.5`, `MEASURED`) where contact occlusion matters most.
2. **4x4 tiled tangent rotation**: A deterministic 4x4 tile of 16 stratified unit XY vectors (`z == 0`, zero net directional bias) rotates the kernel via Gram-Schmidt (`T = normalize(r - N * dot(r, N))`, `B = cross(N, T)`). With only 8 taps per pixel, rotation replaces ugly concentric depth rings with high-frequency stipple that blurs cleanly over a 4x4 neighborhood.
3. **Depth test + smoothstep range-check halo guard**: Each view-space sample `samplePos = fragPos + (T*k.x + B*k.y + N*k.z) * radius` projects to screen pixel `(sx, sy)`. If the G-buffer depth `occluderDepth + bias < sampleDepth`, occlusion is weighted by `smoothstep(0, 1, radius / |fragDepth - occluderDepth|)`. Without range check, a floating foreground sphere projects onto the far back wall and creates an ugly black ring (`minAO = 0.000`, `MEASURED`); with range check enabled, distant foreground occluders contribute zero weight (`minAO = 0.934`, `MEASURED`).
4. **Depth-aware bilateral blur**: A 5x5 spatial Gaussian weighted by `exp(-(|d_tap - d_center| / depthSigma)^2)` and normal affinity removes `100.0%` of flat-surface 4x4 checkerboard noise variance (`0.0400 -> 0.000001`, `MEASURED`) while keeping a sharp depth step edge completely unbled (`fg = 1.0000`, `bg = 0.2000`, `MEASURED`). On GPU (`ssao.metal`), splitting the 5x5 blur into two separable 5-tap 1D passes cuts texture fetches from 25 to 10 per pixel.

### Tuning, CPU reference timing, and Apple Silicon TBDR tradeoffs

| Parameter / Pass | Value / Cost | Tag | Notes |
| --- | --- | --- | --- |
| `sampleCount` / `radius` / `bias` | `8` taps / `0.55-0.65` / `0.025` | GUESS | Starting budget for mobile indoor/character scale |
| `blurDepthSigma` | `0.18-0.22` view units | GUESS | Tight enough to stop bleed across character silhouettes |
| Concave 90-deg corner vs open wall AO | `0.568` vs `1.000` | MEASURED | Verified in `main.swift` check 5 |
| Foreground floating sphere halo (range check ON vs OFF) | `0.934` vs `0.000` | MEASURED | Verified in `main.swift` check 7 |
| CPU 160x120 8-tap raw SSAO + 5x5 bilateral | `2.87 ms` + `3.71 ms` (`6.58 ms` total) | MEASURED | Single-threaded Swift `-O`, Apple Silicon laptop class |
| GPU TBDR half-res 8-tap + separable 5-tap blur (1080p->540p) | `~0.35-0.65 ms` | GUESS | Typical A15/M1-class tile GPU; 4x fewer fragments than full-res |
| GPU TBDR full-res 16-tap + 5x5 non-separable (1080p) | `~2.2-3.5 ms` | GUESS | High L1 texture cache thrash from wide random depth taps; avoid on mobile |

On Apple Silicon TBDR GPUs, running SSAO at **half resolution** (quarter pixel count) with **8 taps**, **`R8Unorm`/`R16Float` AO target**, and a **separable depth-aware bilateral blur** keeps memory bandwidth low and avoids stalling tile memory flush/load cycles. Always resolve/downsample depth into a linear half-res `R16Float` or `R32Float` mip first so random hemisphere taps stay L1-cache coherent.

## Code walk-through

The per-pixel hemisphere sampling and range-check guard in `SSAOLite.swift` compute occlusion in view space without false halos:

```swift
let randVec = rotationTile[tileRow + (x & 3)]
var tangent = randVec - fragNormal * simd_dot(randVec, fragNormal)
let tLen = simd_length(tangent)
tangent = tLen > 1e-4 ? (tangent / tLen)
    : simd_normalize(simd_cross(abs(fragNormal.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0), fragNormal))
let bitangent = simd_cross(fragNormal, tangent)

var occlusion: Float = 0.0
for k in kernel {
    let offset = tangent * k.x + bitangent * k.y + fragNormal * k.z
    let samplePos = fragPos + offset * radius
    let sampleDepth = -samplePos.z
    guard sampleDepth > 1e-3, let proj = cam.project(samplePos) else { continue }
    let sx = Int(proj.x), sy = Int(proj.y)
    guard sx >= 0 && sx < w && sy >= 0 && sy < h else { continue }
    let sIdx = sy * w + sx
    guard gbuffer.valid[sIdx] else { continue }

    let occluderDepth = gbuffer.depth[sIdx]
    if occluderDepth + bias < sampleDepth {
        if useRangeCheck {
            let dz = max(abs(fragDepth - occluderDepth), 1e-5)
            occlusion += Self.smoothstep(0.0, 1.0, radius / dz)
        } else {
            occlusion += 1.0
        }
    }
}
ao[idx] = min(1.0, max(0.0, 1.0 - (occlusion * invSampleCount) * intensity))
```

Notice the `tLen > 1e-4` guard on Gram-Schmidt projection: when a surface normal points directly along `randVec` (for example a vertical wall facing the rotation axis), falling back to an orthogonal axis prevents `NaN` tangent frames.

## Pitfalls

- **Dark foreground halos from missing range check**: Without `smoothstep(0, 1, radius / |fragDepth - occluderDepth|)`, any object floating meters in front of a background wall satisfies `occluderDepth < sampleDepth` and stamps a thick black aura onto the distant wall.
- **Self-occlusion acne on flat or sloping planes**: Setting `bias = 0` or using low-precision `half` depth causes flat floors to self-occlude due to finite depth quantization and grazing hemisphere samples. Keep `z >= 0.15` in the kernel, reconstruct depth in `float`, and apply a small `bias` (`0.02-0.03` scaled by distance).
- **Blurring AO with a plain box/Gaussian filter**: A non-bilateral blur smears dark corner occlusion across foreground silhouettes and washes bright foreground edges into dark background walls. Always gate blur tap weights by `|tapDepth - centerDepth|`.
- **Applying SSAO to direct sunlight**: Physically, ambient occlusion only blocks indirect sky/ambient light. Multiplying direct sun diffuse + specular by SSAO turns sunny outdoor crevices unnaturally black; modulate ambient/IBL fully and direct light lightly (or not at all).
- **Running 16-32 taps at full Retina resolution on iOS**: Wide screen-space depth fetches thrash texture cache lines on mobile TBDR GPUs. Halving resolution (1/4 pixels), linearizing depth once into a compact `R16Float` buffer, and using 8 taps + separable bilateral upsample cuts GPU cost roughly 6x-8x with nearly identical visual quality.

## How we test it

Compile and run the standalone Swift test suite and CPU timing benchmark:

```sh
swiftc -O -swift-version 5 SSAOLite.swift main.swift -o /tmp/t_ssao && /tmp/t_ssao && rm -f /tmp/t_ssao
```

The test harness runs 12 checks verifying: hemisphere kernel bounds (`z > 0`, `len <= 1`), quadratic clustering density near origin (`11` inner vs `5` outer), balanced 4x4 unit XY rotation tile, flat infinite plane zero false darkening (`AO == 1.0000`), concave 90-degree corner darkening (`0.568 < 0.70`), convex outer box edge neutrality (`1.0000`), foreground halo elimination with range check (`0.934` ON vs `0.000` OFF), 5x5 bilateral noise variance reduction (`100.0%`), sharp depth-step edge preservation (`1.0000` / `0.2000`), radius expansion (`159 px` -> `589 px`), sphere-floor contact seam darkening (`0.315` vs `1.000` top pole), and bit-for-bit determinism.

To regenerate the 2x2 visual breakdown from the Swift `--dump` output:

```sh
python3 -B render.py
```

## Try this

1. **See the halo artifact firsthand**: In `main.swift`'s `dumpJSON()`, flip `enableRangeCheck` from `true` to `false`, re-run `python3 -B render.py`, and inspect Panels 2-4 around the floating blue sphere to see the dark silhouette ring appear on the back wall.
2. **Compare 4, 8, and 16 taps**: Change `sampleCount` in `dumpJSON()` between `4`, `8`, and `16` and observe how the 4x4 rotation noise in Panel 2 changes and how well the 5x5 bilateral blur in Panel 3 recovers smooth contact shadows at each tap count.
3. **Break edge preservation intentionally**: Raise `blurDepthSigma` in `dumpJSON()` from `0.22` to `4.0` (effectively turning the bilateral blur into a plain Gaussian) and watch dark floor/corner AO bleed across the silhouette of the floating sphere and corner box.
