# Analytic Sky Dome and Aerial-Perspective Fog

![Analytic Sky Dome and Aerial-Perspective Fog](media/sky-fog.png)

## What it is

A dependency-free Swift (`Foundation` + `simd`) reference implementation and companion Metal shader (`sky_fog.metal`) for a unified analytic procedural sky dome and atmospheric fog system. It smoothly transitions horizon-to-zenith sky gradients across noon, golden sunset, and twilight/night from a single sun direction vector, adds a crisp sun disc with a Henyey-Greenstein Mie forward-scattering halo, and supports four fog models (linear, exponential, exponential-squared, and analytical exponential height fog) whose fog color automatically matches the directional horizon and sun-scatter glow so distant silhouettes melt seamlessly into the sky.

Note: `sky_fog.metal` is a reference Metal Shading Language implementation and is **not compile-checked** (the Metal toolchain was not installed where this skill was written). All mathematical behavior is verified by the compiled Swift reference in `SkyAndFog.swift`.

## When to use / when not

Use this when you need:
- A dynamic time-of-day sky and matching distance/valley fog with zero skybox cubemap memory and zero texture lookups.
- Outdoor 3D worlds (open terrain, flight games, stylized adventure levels) where distant ridges must blend cleanly into the horizon instead of popping against a flat gray fog color.
- Valley mist that pools in low terrain while leaving elevated peaks crisp and visible.

Do not use this when:
- You need physically exact multi-scattering planetary atmospheres viewed from low Earth orbit (use Bruneton or Hillaire LUT-based transmittance/scattering passes instead).
- You need volumetric god-rays, localized clouds, or shadowed light shafts intersecting fog (use froxel volumetric fog or raymarched shadow-map steps).
- Your art style requires painted non-procedural cloudscapes or fixed sci-fi nebulae (use an authored HDR cubemap and sample its lowest mip for directional fog color).

## How it works

1. **Elevation-driven atmospheric palette**: Using `sunAlt = sunDirection.y`, smooth Hermite weights blend three linear-RGB anchor palettes (night, golden sunset, noon). The vertical sky gradient maps `up = max(0, viewDir.y)` via `mix(zenith, horizon, pow(1 - up, horizonExponent))`, keeping the zenith deep azure at noon (`lum = 0.338, B/R = 4.89`) and deep indigo at night (`lum = 0.0203, B/R = 5.67`) while lifting the horizon warm orange during golden hour (`R = 2.63, B = 0.46`).
2. **Henyey-Greenstein Mie halo and sun disc**: Forward scattering around the sun uses the Henyey-Greenstein phase function `HG(cosTheta, g) = (1 - g^2) / (4 * pi * (1 + g^2 - 2*g*cosTheta)^1.5)` with `g = 0.78`, attenuated cleanly to zero as `sunAlt` dips below the horizon (`smoothstep(-0.08, 0.05, sunAlt)`). The crisp sun disc uses an angular `smoothstep` around `sunAngularRadius`.
3. **Four fog models + analytical height fog integral**:
   - **Linear**: `clamp((d - start) / (end - start), 0, 1)`.
   - **Exponential**: `1 - exp(-d * density)`.
   - **Exponential-squared**: `1 - exp(-(d * density)^2)` (clearer foreground, sharper distant falloff).
   - **Exponential height fog**: Integrates `rho(y) = d0 * exp(-b * (y - baseHeight))` analytically along the view ray from `cameraPos` to `targetPos`: `tau = d0 * dist * exp(-b * y0) * (1 - exp(-b * dy)) / (b * dy)`. When `|b * dy| < 1e-4` (near-horizontal ray), it switches smoothly to the midpoint limit `d0 * dist * exp(-b * (y0 + 0.5 * dy))` with zero divide-by-zero NaNs.
4. **Directional aerial-perspective fog color**: Instead of a constant fog RGB, `fogColor(viewDirection:)` evaluates the horizon-clamped analytic sky without the sun disc and adds a forward-scattered sun in-scatter term `pow(max(0, dot(viewDir, sunDir)), 5) * 0.35`. Looking toward a low sun warms the haze (`R/B = 2.92` vs `1.97` looking away, `MEASURED`).

### Tuning & measured profile (Apple Silicon laptop class)

| Parameter / Metric | Value | Tag | Notes |
| --- | --- | --- | --- |
| `mieAnisotropy` (`g`) | `0.78` | GUESS | `0.65` = wide soft haze, `0.88` = tight sun glare |
| `horizonExponent` | `3.0` | GUESS | Controls vertical thickness of horizon glow band |
| `fogBaseDensity` / `heightFalloff` | `0.012-0.025` / `0.05-0.06` | GUESS | Tuned for 20-250 m outdoor mountain scales |
| Noon zenith vs horizon (`lum`, `B/R`) | `0.338 (4.89)` vs `0.698 (1.81)` | MEASURED | Verified in `main.swift` check 1 |
| Height fog at 100 m: valley (`y=0`) vs peak (`y=80`) | `0.918` vs `0.0204` | MEASURED | Verified in `main.swift` check 9 |
| Aerial fog warmth toward vs away from sun (`R/B`) | `2.92` vs `1.97` | MEASURED | Verified in `main.swift` check 11 |
| 100,000 CPU sky + height-fog evaluations | `20.61 ms` (`206.1 ns/eval`) | MEASURED | Single-threaded Swift `-O`, Apple Silicon laptop class |

## Code walk-through

The analytical height-fog integral and directional aerial-perspective composite in `SkyAndFog.swift` avoid numerical raymarching while staying completely continuous for horizontal camera rays (`dy == 0`):

```swift
case .exponentialHeight(let baseDensity, let heightFalloff, let baseHeight):
    let d0 = max(0.0, baseDensity)
    let b = max(0.0, heightFalloff)
    if d0 <= 0 { return 0.0 }
    if b <= 1e-6 { return Self.clamp01(1.0 - exp(-d0 * distance)) }

    let y0 = cameraPos.y - baseHeight
    let dy = delta.y
    let bdy = b * dy
    let expArg0 = max(-40.0, min(40.0, -b * y0))
    let opticalDepth: Float
    if abs(bdy) < 1e-4 {
        let midArg = max(-40.0, min(40.0, -b * (y0 + 0.5 * dy)))
        opticalDepth = d0 * distance * exp(midArg)
    } else {
        let factor = (1.0 - exp(max(-40.0, min(40.0, -bdy)))) / bdy
        opticalDepth = d0 * distance * exp(expArg0) * factor
    }
    return Self.clamp01(1.0 - exp(-max(0.0, opticalDepth)))
```

`sky_fog.metal` mirrors this exact branch (`abs(bdy) < 1e-4`) inside `applyExponentialHeightFog(...)` so terrain and sky shaders stay mathematically synchronized.

## Pitfalls

- **Divide-by-zero horizontal banding in height fog**: Naively evaluating `(1 - exp(-b * dy)) / (b * dy)` produces `0 / 0 = NaN` along the exact horizon pixel row (`dy == 0`), creating a black or flickering horizontal stripe across the viewport. Always guard `abs(b * dy) < 1e-4` with the midpoint limit.
- **Unclamped `exp(-b * y0)` overflow in deep caves**: If a player descends far below `baseHeight` (`y0 < 0`), `-b * y0` becomes large and positive, overflowing `half`/`float` `exp()` to `Inf` and breaking `1 - exp(-Inf)` or multiplying `0 * Inf = NaN`. Clamp exponents to `[-40, 40]` (or `[-10, 10]` in `half`).
- **Flat gray fog silhouettes against a colorful sky**: Using a single static fog color makes far mountains appear as dark cutouts against a bright orange sunset or glowing cutouts against a night sky. Drive fog color from the same analytic horizon + Mie in-scatter function as the sky dome.
- **Forgetting to suppress sun radiance below the horizon**: Without `smoothstep(-0.08, 0.05, sunDir.y)`, the Henyey-Greenstein halo and sun disc shine straight through the ground plane at night and brighten the night sky falsely.
- **Applying fog in sRGB instead of linear HDR space**: Blending fog after gamma encoding dulls the warm Mie in-scattering glow and creates muddy gray fringes around silhouettes. Composite fog in linear space before filmic tonemapping and sRGB conversion.

## How we test it

Compile and run the standalone Swift test suite:

```sh
swiftc -O -swift-version 5 SkyAndFog.swift main.swift -o /tmp/t_skyfog && /tmp/t_skyfog && rm -f /tmp/t_skyfog
```

The test harness runs 12 checks verifying: noon zenith darkness and blue ratio vs horizon, sharp sun disc radiance peak, Mie forward-scattering halo boost, sunset orange horizon shift, night dark indigo zenith with zero NaN across the hemisphere, exact linear fog boundaries, strict monotonicity of exponential and exp-squared fog in `[0, 1)`, exp-squared short-vs-far crossover, monotonic altitude clearing of height fog, continuity at `dy == 0`, warm-toward-sun aerial fog shift, and bit-for-bit determinism.

To regenerate the 2x2 visual comparison from the Swift `--dump` output:

```sh
python3 -B render.py
```

## Try this

1. **Animate a full sun arc**: Loop `elevationDegrees` from `-18` to `+65` in `SkyConfig.fromSunAngles(...)` and inspect how `atmosphericPalette()` transitions continuously from indigo night to golden-hour orange to noon azure without manual keyframe switches.
2. **Swap fog mood from clear mountain air to swamp mist**: In `main.swift`'s `dumpJSON()`, raise `fogDensity` to `0.045` and `fogFalloff` to `0.18` to create a dense, low-lying valley blanket that stops sharply halfway up the foothills while peaks stay crisp.
3. **Tune Mie haze anisotropy**: Change `mieAnisotropy` from `0.78` to `0.55` (humid hazy afternoon) and `0.92` (crisp alpine air with a tight sun corona) and compare the sunset halo spread in `render.py`.
