# Dissolve and edge glow

![Procedural dissolve of a shaded shield across four stages with glowing HDR ember edges](media/dissolve.png)

*CPU render of a metallic-and-enamel shield dissolving at `progress = 0.15, 0.40, 0.65, 0.85` with retreating HDR embers, charred soot rim, bloom halo, and ACES filmic roll-off. Render: [render.py](render.py).*

## What it is

Noise-driven dissolve disintegrates a mesh organically by discarding fragments whose procedural or sampled noise value falls below a rising threshold, while lighting a narrow band right at the retreating cut edge with high-dynamic-range (HDR) embers and an optional charred soot ring immediately inside the surviving surface.

## When to use / when not

Use dissolve + edge glow for enemy death disintegration, teleportation/spawn materialization, burning parchment, shield shatters, and sci-fi cloaking transitions. It works on any opaque mesh with a single extra noise lookup or cheap 3D procedural fBm (which also avoids UV seams). Do not use fragment `discard_fragment()` dissolve across huge full-screen layers on Apple Silicon TBDR GPUs without care: alpha-discard disables early-Z rejection on that draw call, so switch the material pipeline back to standard opaque once `progress == 0` and cull the mesh as soon as `progress == 1`.

## How it works

1. **Bounded procedural value-fBm noise.** Combine `N` octaves of smoothstep-interpolated 2D or 3D lattice value noise and divide by the exact geometric sum of octave amplitudes. Across 5,000 random samples, 2D fBm stays strictly inside `[0.116, 0.893]` and 3D fBm inside `[0.131, 0.873]` (MEASURED), with continuous crossing across integer grid boundaries (`delta = 0.00008` over `0.002` units, MEASURED).
2. **Boundary-safe threshold remapping.** Using `progress` directly as the cut threshold causes two classic bugs: at `progress = 0`, low-noise pixels (`noise < edgeWidth`) already glow before the dissolve starts; at `progress = 1`, pixels with `noise == 1.0` survive as floating sparks. Remapping by the full transition band `totalBand = edgeWidth + charWidth`:
   `cut = progress * (1 + totalBand) - totalBand`
   places `cut = -totalBand` at `progress = 0` (`0/1001` discarded, `maxGlow = 0`, MEASURED) and `cut = 1.0` (with `progress >= 1.0` guard) at `progress = 1` (`1001/1001` discarded, MEASURED). On a uniform ramp with `edgeWidth = 0.08`, the glowing pixel fraction measures `0.0795` (MEASURED), and across a 64x64 fBm field discarded pixels increase monotonically from `0` to `4096` (`1330 px` at `progress = 0.50`, MEASURED).
3. **Ember glow + charred soot ring.** Let `d = noise - cut` for surviving pixels (`d >= 0`). The glow mask `1 - smoothstep(0, edgeWidth, d)` peaks at `1.0000` right on the cut edge and decays monotonically to `0.0` at `d >= edgeWidth` (MEASURED). Immediately past the glow, a charred mask blends the albedo toward dark soot (`char = 0.98`, lowering surface luminance from `0.568` to `0.140`, MEASURED), making bright embers pop by contrast.
4. **ACES filmic tone map for HDR embers.** Driving the inner cut edge with HDR linear intensities like `(6.0, 1.5, 0.15)` and clamping directly to `[0, 1]` clips both R and G to `1.0`, flattening hot orange into harsh yellow `(1.000, 1.000, 0.150)`. Passing the HDR color through the Narkowicz ACES filmic curve rolls it smoothly to `(0.993, 0.877, 0.215)` (MEASURED), preserving warm orange-to-incandescent hue separation. On CPU (Apple Silicon laptop class), evaluating 256x256 4-octave fBm + dissolve + ACES takes `10.24 ms` (MEASURED).

| Parameter / Metric | Value | Kind | Effect |
|---|---|---|---|
| `edgeWidth` | `0.06` to `0.10` | GUESS | Noise-space thickness of glowing ember band |
| `charWidth` | `0.03` to `0.05` | GUESS | Width of dark soot ring just inside solid edge |
| `glowCoreHDR` / `glowOuterHDR` | `(12, 5.5, 1.4)` / `(5.5, 1.0, 0.08)` | GUESS | HDR white-hot core and orange outer ember color |
| `octaves` (fBm) | `4` | GUESS | Silhouette organic detail vs ALU cost |
| Glow band fraction (`edgeWidth = 0.08`) | `0.0795` | MEASURED | Matches requested band width within 0.5% |
| Charred vs solid luminance | `0.140` vs `0.568` | MEASURED | Dark soot ring boosts perceived ember brightness |
| ACES vs naive clamp on `(6.0, 1.5, 0.15)` | `(0.993, 0.877, 0.215)` vs `(1.0, 1.0, 0.15)` | MEASURED | Preserves orange hue roll-off without flat yellow |
| 256x256 CPU fBm + dissolve (Apple Silicon laptop class) | `10.24 ms` | MEASURED | Reference CPU throughput (GPU fragment shader uses a prebaked noise texture) |

## Code walk-through

From [DissolveGlow.swift](DissolveGlow.swift):

```swift
public func remappedCutThreshold(progress: Float, edgeWidth: Float, charWidth: Float) -> Float {
    let p = max(0.0, min(1.0, progress))
    let totalBand = max(0.0, edgeWidth) + max(0.0, charWidth)
    return p * (1.0 + totalBand) - totalBand
}

public func evaluateDissolve(
    noiseValue: Float, progress: Float, baseColor: SIMD3<Float>, config: DissolveConfig
) -> DissolveSample {
    let p = max(0.0, min(1.0, progress))
    let n = max(0.0, min(1.0, noiseValue))
    let cut = remappedCutThreshold(progress: p, edgeWidth: config.edgeWidth, charWidth: config.charWidth)
    if p >= 1.0 || n < cut {
        return DissolveSample(discarded: true, cutThreshold: cut, glowFactor: 0, charFactor: 0, hdrColor: .zero, ldrColor: .zero)
    }
    let distFromCut = n - cut
    let glowFactor = config.edgeWidth > 1e-6 ? (1.0 - smoothstep(0.0, config.edgeWidth, distFromCut)) : 0.0
    let charFactor: Float = config.charWidth > 1e-6
        ? smoothstep(max(0, config.edgeWidth * 0.75), config.edgeWidth, distFromCut)
          * (1.0 - smoothstep(config.edgeWidth, config.edgeWidth + config.charWidth, distFromCut))
        : 0.0
    let surface = baseColor + (config.charTint - baseColor) * (charFactor * 0.85)
    let ember = config.glowOuterHDR + (config.glowCoreHDR - config.glowOuterHDR) * (glowFactor * glowFactor)
    let hdr = surface * (1.0 - glowFactor * 0.6) + ember * glowFactor
    return DissolveSample(discarded: false, cutThreshold: cut, glowFactor: glowFactor, charFactor: charFactor, hdrColor: hdr, ldrColor: acesFilmic(hdr))
}
```

`remappedCutThreshold` guarantees clean endpoints at both `progress = 0` and `progress = 1`. Inside `evaluateDissolve`, `glowFactor` peaks right where `distFromCut == 0`, `charFactor` forms a smooth bell just past `edgeWidth`, and `acesFilmic` compresses the resulting HDR ember into display range.

[dissolve.metal](dissolve.metal) contains the matching Metal fragment shader with `discard_fragment()`, HDR burn edge, charred rim, and inline ACES filmic tone map. Note that `dissolve.metal` is **not compile-checked** (the Metal toolchain was not installed where this was written).

## Pitfalls

1. **Forgetting to remap `progress` by `edgeWidth + charWidth`.** Without remapping, idle props show glowing speckles at `progress = 0` and stubborn stray pixels survive at `progress = 1`.
2. **Clamping HDR glow colors instead of tone mapping.** Multiplying orange `(1.0, 0.25, 0.02)` by `6.0` and saturating to `[0, 1]` turns the entire core into flat cartoon yellow `(1.0, 1.0, 0.12)`. Keep the render target HDR (`.rgba16Float`) and run ACES once at the end, or apply ACES inline for LDR pipelines.
3. **Leaving `discard_fragment()` enabled on non-dissolving meshes.** On Apple TBDR GPUs, any fragment shader with `discard_fragment()` disables early hidden-surface removal (HSR) for those triangles. Use a separate pipeline state without discard for normal opaque rendering and swap in the dissolve PSO only while `0 < progress < 1`.
4. **UV seams breaking the burn front.** Sampling 2D noise with artist UVs creates visible straight cut lines along UV chart boundaries. Sample 3D object-space position noise (or triplanar projection) for seamless wraps around curved characters.
5. **Single-sided backface culling showing paper-thin holes.** Once a mesh opens up, players see inside the hull. Disable backface culling during dissolve and tint backfaces dark charred ember so the disintegrating shell reads as solid.

## How we test it

```sh
swiftc -O -swift-version 5 DissolveGlow.swift main.swift -o /tmp/t_dis && /tmp/t_dis && rm -f /tmp/t_dis
```

12 checks verify: strict `[0, 1]` bounds for 2D/3D fBm, 100% opaque zero-glow behavior at `progress = 0`, 100% discard including `noise == 1.0` at `progress = 1`, glow band pixel fraction matching `edgeWidth`, monotonic glow decay from the cut edge, charred ring placement and luminance darkening, monotonic discarded area across 64x64 fBm, ACES hue preservation vs naive clamp, 3D fBm lattice continuity, zero-width binary clip stability, untouched interior solid colors, and bit-identical determinism. Expected last line: `all checks PASS`. Render the 4-stage shield image with `python3 -B render.py`.

## Try this

1. Swap `glowCoreHDR` and `glowOuterHDR` to arcane cyan `(2.0, 8.0, 14.0)` and deep violet `(0.9, 0.15, 5.0)` in [render.py](render.py) to create a sci-fi teleportation dissolve.
2. Add a vertical object-space bias `noise = clamp(fbm * 0.65 + (uv.y * 0.35), 0, 1)` so the burn sweeps upward from feet to head instead of opening randomly everywhere.
3. Set `charWidth = 0.0` and re-run [render.py](render.py) to see how much visual punch the narrow charred ring adds behind the glowing embers.
