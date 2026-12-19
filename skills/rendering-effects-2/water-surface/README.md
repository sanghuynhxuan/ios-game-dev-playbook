# Water surface

![Angled water surface over sloped sandy seabed with shoreline foam, Beer-Lambert gradient, sun glitter, and analytical transmittance and Fresnel curves](media/water.png)

*CPU reference: (left) angled shore view with 4-wave ripples, shoreline depth-fade foam, shallow turquoise to deep navy Beer-Lambert absorption, grazing sky reflection, and sun glitter; (right) Beer-Lambert RGB transmittance vs depth and Schlick Fresnel reflectance vs incidence angle. Render: [render.py](render.py).*

## What it is

A lightweight real-time water shader combines four physical ingredients: summed directional **Gerstner/sine waves** with exact analytic normals, **Beer-Lambert** exponential depth absorption (`exp(-depth * k_RGB)`), **Schlick Fresnel** (`F0 = 0.02`) blending refracted underwater color into reflected sky at grazing angles, **shoreline depth-fade foam** modulated by drifting noise, and **Blinn-Phong** sun glitter across tilted wave facets.

## When to use / when not

Use this analytic 4-wave model for coastal bays, lakes, rivers, pools, stylized oceans, and mobile 3D games where 60 fps matters more than full FFT ocean spectrum simulation. It needs zero compute-shader FFT textures, scales trivially to iPhone/iPad GPUs, and provides closed-form heights and normals on the CPU for boat buoyancy. Do not use a 4-wave sum alone for open-ocean storm cinematics with breaking spray crests or interactive wake ripples; pair it with an FFT spectrum or a 2D wave-equation heightmap for interactive wakes.

## How it works

1. **Multi-wave Gerstner displacement and analytic normals.** Each directional wave `i` has unit direction `d_i`, amplitude `A_i`, wave number `k_i = 2*pi / lambda_i`, deep-water dispersion frequency `omega_i = sqrt(9.81 * k_i)`, and steepness `S_i`. Horizontal displacement `(S_i / k_i) * d_i * cos(phase)` pinches wave crests while broadening troughs. Summing partial derivatives `dP/dx` and `dP/dz` gives the exact unit normal `N = normalize(cross(dP/dz, dP/dx))`, matching finite-difference tangents within `0.000056` (`0.000046` for pure height-field waves, MEASURED across 25 samples). Keeping `sum(S_i) <= 1.0` guarantees a positive 2D horizontal Jacobian (`0.333 > 0` at `sum = 0.900`, MEASURED), preventing waves from folding into self-intersecting loops.
2. **Beer-Lambert depth absorption.** Light traveling through water of depth `d` attenuates exponentially by wavelength: `T = exp(-d * k_RGB)` with `k_RGB = (0.45, 0.12, 0.05) / m`. Red drops off fastest, leaving shallow sand bright turquoise (`lum = 0.619` at `0.75 m`, MEASURED) and deep water rich navy (`lum = 0.252` at `12 m`, MEASURED). At `4 m` depth, transmittance measures `R = 0.165, G = 0.619, B = 0.819` (MEASURED).
3. **Schlick Fresnel reflection.** Water has refractive index ~`1.333`, giving normal-incidence reflectance `F0 = ((1 - 1.333)/(1 + 1.333))^2 ≈ 0.02`. Using `F = F0 + (1 - F0) * (1 - cos(theta))^5`, looking straight down reflects only `2.0%` sky (`0.020`, MEASURED), rises to `5.1%` at `60 deg` (`0.051`, MEASURED), and reaches `100%` mirror reflection at grazing `90 deg` (`1.000`, MEASURED).
4. **Shoreline foam and sun glitter.** When water column depth falls below `foamDepth` (`0.65 m`), `1 - smoothstep(0, foamDepth, depth)` modulated by scrolling 2D noise activates frothy shoreline foam (`avg 1.00` at `0.08 m` vs exact `0.0` at `>= 0.65 m`, MEASURED). Blinn-Phong specular `pow(max(0, N.H), shininess) * intensity` peaks at `4.00` when wave normals align with the sun-view half vector and falls to `0.00003` off-axis (MEASURED). On CPU (Apple Silicon laptop class), 100,000 4-wave Gerstner evaluations run in `17.32 ms` (MEASURED).

| Parameter / Metric | Value | Kind | Effect |
|---|---|---|---|
| `absorptionRGB` | `(0.45, 0.12, 0.05) / m` | GUESS | Per-meter R/G/B Beer-Lambert decay rates |
| `totalSteepness` | `0.72` (clamp `<= 0.92`) | GUESS | Crest sharpness without self-intersecting loops |
| `f0` | `0.02` | GUESS | Water Fresnel reflectance at normal incidence |
| `foamDepth` | `0.65 m` | GUESS | Max depth where shoreline foam band appears |
| `sunShininess` / `sunIntensity` | `180` / `4.2` | GUESS | Tightness and brightness of sun glitter sparkles |
| Analytic vs FD normal error (Gerstner / height) | `0.000056` / `0.000046` | MEASURED | Analytic derivatives match numerical gradients |
| Beer-Lambert transmittance at `4.0 m` | `R=0.165, G=0.619, B=0.819` | MEASURED | Red absorbs fastest, shifting color to cyan-blue |
| 100k 4-wave Gerstner evals (Apple Silicon laptop class) | `17.32 ms` | MEASURED | Fast enough for CPU buoyancy + GPU vertex waves |

## Code walk-through

From [WaterSurface.swift](WaterSurface.swift):

```swift
public func evaluateGerstnerSurface(
    restXZ: SIMD2<Float>, time: Float, waves: [WaveComponent]
) -> GerstnerSurfaceSample {
    var pos = SIMD3<Float>(restXZ.x, 0.0, restXZ.y)
    var dPdx = SIMD3<Float>(1.0, 0.0, 0.0)
    var dPdz = SIMD3<Float>(0.0, 0.0, 1.0)
    for w in waves {
        if w.amplitude <= 1e-7 { continue }
        let k = w.waveNumber
        let phase = k * (w.direction.x * restXZ.x + w.direction.y * restXZ.y) - w.angularFrequency * time
        let s = sin(phase), c = cos(phase)
        let horiz = (w.steepness / k) * c
        pos.x += w.direction.x * horiz
        pos.y += w.amplitude * s
        pos.z += w.direction.y * horiz
        dPdx += SIMD3<Float>(-w.steepness * w.direction.x * w.direction.x * s,
                             k * w.amplitude * w.direction.x * c,
                             -w.steepness * w.direction.x * w.direction.y * s)
        dPdz += SIMD3<Float>(-w.steepness * w.direction.x * w.direction.y * s,
                             k * w.amplitude * w.direction.y * c,
                             -w.steepness * w.direction.y * w.direction.y * s)
    }
    return GerstnerSurfaceSample(position: pos, normal: simd_normalize(simd_cross(dPdz, dPdx)), dPdx: dPdx, dPdz: dPdz)
}

public func beerLambertTransmittance(depth: Float, absorptionRGB: SIMD3<Float>) -> SIMD3<Float> {
    let d = max(0.0, depth)
    return SIMD3<Float>(exp(-d * absorptionRGB.x), exp(-d * absorptionRGB.y), exp(-d * absorptionRGB.z))
}
```

Accumulating `dPdx` and `dPdz` directly inside the wave loop avoids extra finite-difference taps and produces exact surface normals even on coarse meshes. `beerLambertTransmittance` clamps negative depth to `0` so wet beach geometry above the waterline never overflows `exp(+x)`.

[water.metal](water.metal) contains the matching Metal vertex Gerstner displacement shader and fragment Beer-Lambert / Schlick Fresnel / shoreline foam / Blinn-Phong glitter shader. Note that `water.metal` is **not compile-checked** (the Metal toolchain was not installed where this was written).

## Pitfalls

1. **Letting summed Gerstner steepness exceed `1.0`.** When `sum(S_i) > 1`, the horizontal derivative flips negative near wave peaks, creating inside-out loops and inverted black normals. Always normalize steepness sums to `<= 0.95`.
2. **Using raw hardware depth buffer values as meters in Beer-Lambert.** Non-linear depth (`0..1`) compresses almost everything near the far plane to `0.999`. Linearize both scene depth and water fragment depth into view-space meters before computing `waterDepth = seabedLinearZ - waterLinearZ`.
3. **Aliasing high-frequency wave ripples near the horizon.** Tiny short-wavelength waves shimmer into noisy specular salt-and-pepper far from the camera. Dampen high-frequency normal slope with distance (`1 / (1 + c * dist^2)`) or blend into a rougher GGX specular lobe at grazing distances.
4. **Hard water-to-beach seam.** Without shoreline alpha/foam feathering or shallow depth fade, the water plane slices the terrain mesh in a razor-sharp geometric line. Fade refracted seabed smoothly to `1.0` transmittance at `depth = 0` and overlay drifting shoreline foam.
5. **Forgetting to copy the opaque scene before drawing refractive water.** In Metal, you cannot sample the same color/depth attachments you are rendering into; blit or resolve the opaque pass to a readable copy before the transparent water pass.

## How we test it

```sh
swiftc -O -swift-version 5 WaterSurface.swift main.swift -o /tmp/t_wat && /tmp/t_wat && rm -f /tmp/t_wat
```

12 checks verify: calm water returning height `0` and exact normal `(0, 1, 0)`, analytic height-field normal matching finite differences within `1e-3`, analytic Gerstner normal matching finite-difference `cross(dP/dz, dP/dx)` within `1e-3`, steepness clamping keeping `sum <= 1` and horizontal Jacobian `> 0`, monotonic Beer-Lambert decay with `R < G < B`, Schlick Fresnel at `0 deg / 60 deg / 90 deg`, shoreline foam activation near shore and `0.0` in deep water, Blinn-Phong sun glitter peak and off-axis drop-off, smooth wave advancement over 60 explicit `dt` steps, shallow-turquoise to deep-navy shading shift, negative depth clamping, and bit-identical determinism. Expected last line: `all checks PASS`. Render scene and plots with `python3 -B render.py`.

## Try this

1. Change `absorptionRGB` in [render.py](render.py) to murky swamp values `(0.35, 0.25, 0.70)` (high blue absorption) and watch the shoreline turn emerald-olive instead of tropical turquoise.
2. Disable `clampWaveSteepness` in a local test with three steepness `0.7` waves and watch the horizontal Jacobian turn negative as crests fold over themselves.
3. Lower `sunShininess` from `180` to `24` to see how a rough overcast sun sheen compares against crisp midday specular glitter.
