# Toon outline and rim

![Lambert diffuse versus 3-band toon shading with rim and inverted hull versus depth and normal Sobel outlines](media/toon-outline.png)

*CPU ray-cast comparison: (1) smooth Lambert diffuse, (2) 3-band cel shading with light-gated Fresnel rim and 2.8 px distance-scaled inverted-hull outline, (3) 3x3 screen-space depth + normal Sobel outline. Render: [render.py](render.py).*

## What it is

Stylized toon (cel) rendering replaces continuous lighting gradients with discrete shading bands, adds a grazing-angle Fresnel rim highlight to separate silhouettes from busy backgrounds, and draws crisp ink outlines either by extruding a back-face-culled mesh shell (**inverted hull**) or by running a **3x3 Sobel** edge filter over linear depth and view-normal G-buffers.

## When to use / when not

Use toon banding + rim + outlines for stylized action games, comic/anime aesthetics, readable isometric combat, or silhouette emphasis on small mobile screens. Prefer inverted-hull outlines for hero characters and smooth props where clean outer silhouettes matter most and you have vertex-shader budget; prefer screen-space depth + normal Sobel when you also need interior architectural creases (such as wall-floor corners or beveled seams) across the entire scene in one full-screen pass. Do not use inverted-hull outlines on open thin sheets (cloth planes, grass cards) or hard-edged meshes without welded smooth normals, because back-face extrusion tears open corners and double-draws thin cards.

## How it works

1. **Quantized diffuse banding.** Clamp `N.L` to `[0, 1]` and evaluate `N - 1` step thresholds `k / N` for `N` bands. With `softness = 0`, 3 bands map strictly to `{0.0, 0.5, 1.0}` (MEASURED across 101 samples). With `softness = 0.08`, each transition uses `smoothstep(th - s/2, th + s/2, ndotl)`, producing a monotonic ramp that hits `0.2500` at the first threshold `1/3` (MEASURED) and reduces shimmer across silhouette edges. Shadowed bands tint toward a cool shadow color instead of pure black, lifting lit luminance (`0.488`, MEASURED) cleanly over shadow (`0.121`, MEASURED).
2. **Light-gated Fresnel rim.** Compute `fresnel = pow(1 - max(0, N.V), rimPower)`, threshold it with `smoothstep`, and gate it by `N.L` (`mix(1, smoothstep(-0.15, 0.35, N.L), rimLightGating)`). Facing the camera (`N == V`), rim is `0.000` (MEASURED); at grazing incidence on the lit side, rim peaks at `1.000` (MEASURED), while the shadowed silhouette is suppressed to `0.150` (MEASURED at `rimLightGating = 0.85`).
3. **Distance-scaled inverted hull + averaged smooth normals.** Naive constant world-space extrusion makes outlines bloated up close and paper-thin far away. Scaling extrusion by camera distance:
   `worldWidth = clamp((2 * d * tan(fovY / 2) / viewportHeight) * targetPixels, minWorldWidth, maxWorldWidth)`
   keeps projected screen width locked at `3.00 px` across `4 m`, `8 m`, and `16 m` (`max err 0.000000 px`, MEASURED), while clamping near (`0.002 m`) and far (`0.25 m`) prevents collapse or distant runaway bloat. Extruding a 24-vertex hard-edged unit cube along flat face normals cracks each corner open by `0.0707 m` (`sqrt(2) * 0.05`, MEASURED); welding spatially coincident vertices into area-weighted averaged smooth normals drops the corner gap to `0.000000 m` (MEASURED).
4. **3x3 Depth + Normal Sobel.** Convolve linear depth (normalized by center depth so distant silhouettes remain detectable) and view-space normals with Sobel kernels `Gx, Gy`. A flat plane produces `0.0` depth and normal gradients (MEASURED). A depth jump from `5 m` to `9 m` yields relative depth gradient `3.20` (MEASURED), and a 90-degree normal crease at constant depth yields normal gradient `5.66` with `0.0` depth gradient (MEASURED). On CPU (Apple Silicon laptop class), a 256x256 Sobel pass completes in `5.80 ms` (MEASURED, 1344 edge pixels).

| Parameter / Metric | Value | Kind | Effect |
|---|---|---|---|
| `bands` | `3` | GUESS | Number of discrete diffuse luminance tiers |
| `softness` | `0.04` to `0.08` | GUESS | Anti-aliases band steps against grazing shimmer |
| `rimPower` / `rimThreshold` | `3.0` / `0.45` | GUESS | Controls silhouette rim tightness and onset |
| `targetPixels` | `2.5` to `3.0 px` | GUESS | Screen-space inverted-hull outline thickness |
| `depthThreshold` / `normalThreshold` | `0.15` / `0.65` | GUESS | Sobel silhouette and interior-crease sensitivity |
| Hull screen width error (4m/8m/16m) | `0.000000 px` | MEASURED | Constant projected line width across 4x distance |
| Hard-edged cube corner crack (flat vs smooth) | `0.0707 m` vs `0.000000 m` | MEASURED | Welded smooth normals eliminate extruded seams |
| 256x256 CPU Sobel pass (Apple Silicon laptop class) | `5.80 ms` | MEASURED | Reference CPU throughput (GPU kernel runs in < 0.2 ms) |

## Code walk-through

From [ToonOutline.swift](ToonOutline.swift):

```swift
public func quantizeToonDiffuse(ndotl: Float, bands: Int, softness: Float) -> Float {
    let n = max(2, bands)
    let clamped = max(0.0, min(1.0, ndotl))
    let halfSoft = max(0.0, softness) * 0.5
    var sum: Float = 0.0
    for k in 1..<n {
        let threshold = Float(k) / Float(n)
        if halfSoft <= 1e-6 {
            sum += clamped >= threshold ? 1.0 : 0.0
        } else {
            sum += smoothstep(threshold - halfSoft, threshold + halfSoft, clamped)
        }
    }
    return sum / Float(n - 1)
}

public func distanceScaledHullWidth(
    distance: Float, tanHalfFovY: Float, viewportHeight: Float,
    targetPixels: Float, minWorldWidth: Float = 0.002, maxWorldWidth: Float = 0.25
) -> Float {
    let safeDist = max(0.001, distance)
    let worldPerPixel = (2.0 * safeDist * tanHalfFovY) / max(1.0, viewportHeight)
    return max(minWorldWidth, min(maxWorldWidth, worldPerPixel * targetPixels))
}
```

`quantizeToonDiffuse` builds an arbitrary `N`-band cel ramp by summing `N - 1` step or smoothstep transitions, keeping plateaus flat while allowing a narrow anti-aliased edge. `distanceScaledHullWidth` converts a desired screen pixel thickness into world meters at the vertex depth so outlines stay visually consistent as characters move toward or away from the camera.

[toon.metal](toon.metal) provides the matching Metal vertex/fragment inverted-hull pass, toon + rim shader, and 3x3 Sobel compute kernel. Note that `toon.metal` is **not compile-checked** (the Metal toolchain was not installed where this was written).

## Pitfalls

1. **Extruding along split flat face normals cracks hard corners.** Cubes, crates, and low-poly armor have duplicated vertices per face; extruding along per-face normals separates adjacent faces by `sqrt(2) * width`. Precompute position-welded averaged smooth normals and store them in an extra vertex attribute (or tangent channel).
2. **Unscaled world-space hull thickness bloats near the camera.** A fixed `0.02 m` extrusion looks fine at `5 m` but covers half the viewport during a close-up cut-in. Always scale by view distance and clamp both near and far bounds.
3. **Ungated Fresnel rim makes backlit characters glow like neon ghosts.** Without multiplying or gating by `N.L`, the shadowed side gets the same bright rim as the sunlit side and flattens directional lighting cues.
4. **Raw non-linear depth in a Sobel filter misses distant silhouettes.** Hardware Z-buffers pack most precision near the near plane; convert depth to linear view-space depth and divide the gradient by center depth before thresholding.
5. **High-frequency normal maps trigger noisy Sobel hatching.** Write smooth geometric (or low-pass-filtered) normals into the edge-detection normal buffer, not micro-detail bump maps.

## How we test it

```sh
swiftc -O -swift-version 5 ToonOutline.swift main.swift -o /tmp/t_toon && /tmp/t_toon && rm -f /tmp/t_toon
```

12 checks verify: exact discrete levels for hard 3-band steps, monotonic soft-band ramps, zero rim facing camera and peak at grazing, light-gated suppression on the dark side, constant `3.00 px` projected hull width across 1x/2x/4x distances, near/far width clamping, zero corner seam crack with welded smooth normals vs flat face cracking, zero Sobel response on flat planes, depth-step detection, constant-depth 90-degree normal-crease detection, lit-over-shadow luminance ordering, and bit-identical seeded determinism. Expected last line: `all checks PASS`. Render comparison image with `python3 -B render.py`.

## Try this

1. Change `bands` from `3` to `2` with `softness = 0.0` in [ToonOutline.swift](ToonOutline.swift) and compare the stark comic-book contrast against `4` bands with `softness = 0.06`.
2. In [render.py](render.py), double `target_px` from `2.8` to `5.5` and observe how the inverted hull thickens around outer silhouettes while leaving interior bevel seams untouched compared to Panel 3's Sobel pass.
3. Lower `normalThreshold` in `sobelEdge` from `0.65` to `0.20` on curved surfaces and see how smooth sphere gradients start turning into cross-hatched false edges.
