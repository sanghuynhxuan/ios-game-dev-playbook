# Shadow mapping: acne, peter panning, bias, PCF

![shadow bias comparison](media/shadow-bias.png)

*CPU shadow map (96x96 texels) of a sphere on a ground plane, light at about 31 degrees. Top left: no bias gives stripes on the ground and rings on the sphere. Top right: a large constant bias makes the shadow start late. Bottom: slope scaled bias, and slope scaled bias with a 3x3 PCF filter. Render: [render.py](render.py).*

## What it is

A shadow map is a depth image rendered from the light. A pixel is in shadow if something nearer to the light was stored in the map at its position. Because the map has finite resolution, the depth stored for a texel is the depth at the texel *center*, not at the exact spot you are shading, so a lit surface sometimes looks "behind" its own stored depth. That is **shadow acne**. A **bias** pushes the comparison to fix it, but too much bias detaches the shadow from its caster (**peter panning**).

## When to use / when not

Use shadow mapping for dynamic shadows from the sun or a spotlight, on any iOS GPU. Skip it, and use a baked lightmap or a blob (a dark decal under a character) when: shadows need not move (static levels), you are GPU bound on an older iPhone, or the art style is flat. A fake blob shadow costs one quad.

## How it works

**Where acne comes from.** A flat surface at an angle `theta` between its normal and the light direction. A texel covers `texel` world units across the light's view. Moving half a texel changes the surface's depth (distance along the light direction) by up to `(texel / 2) * tan(theta)`. For ground at 30 degrees elevation, `theta = 60 degrees`, `tan = 1.73`; with 0.25 unit texels the worst error is 0.2165 units (test 2). Any bias below that leaves acne. Test 1: with bias 0, 1986 of 4000 lit ground points are wrongly shadowed.

**Slope scaled bias** adapts the bias to the surface: `bias = c + k * texel * tan(theta)`, with `tan` clamped (grazing angles blow up). With `k` a little above 0.5 acne disappears (test 3: bias 0.239 removes all of it, k = 0.55 in 2D). Facing the light the bias is tiny (0.036 in test 4), at grazing angles it is large (1.22), which is exactly what the geometry needs and what a single constant bias cannot do.

**Peter panning.** Bias shifts where the shadow starts. A vertical wall on the ground, light at 30 degrees: the shadow on the ground starts at `bias * cos(elevation)` from the wall (test 6: 0.083 for bias 0.1, 0.349 for bias 0.4; theory 0.087 and 0.346). The shadow floats away from the contact point.

**PCF (percentage closer filtering).** Compare against several neighboring texels and average the 0/1 results. This softens the stair-stepped edge (test 9: a 7 tap filter makes 195 of 800 samples near the edge partly lit; a single tap makes none). The catch: neighbors are farther away, so their depth error is larger. The bias must cover `(radius + 0.5)` texels, so a 3x3 PCF needs about `k = 1.5 to 2` instead of `0.5`. The render uses `k = 1.8` for the PCF panel.

| Technique | Fixes | Cost / catch |
|---|---|---|
| Constant bias | small acne | peter panning, fails at grazing angles |
| Slope scaled bias | acne at all angles | needs tuning of `k` and a clamp |
| Normal offset (move the receiving point along N by about 1 to 2 texels) | acne, with less peter panning than depth bias | flatter silhouettes if too big |
| Front face culling in the depth pass | acne on closed meshes | breaks thin or open meshes |
| Higher resolution / cascades / tighter light frustum | smaller `texel`, so everything above needs less bias | memory and pass cost (guess: 2048x2048 depth is 16 MB at 32 bit) |
| Hardware compare sampler (`sample_compare`) | free 2x2 PCF | none, use it |

## Code walk-through

The whole lookup ([Shadow.swift](Shadow.swift)); the map is rendered at texel centers, exactly like a rasterizer:

```swift
func lookup(_ s: Float) -> Float {
    let i = Int(floorf((s - origin) / texel))
    return (i >= 0 && i < depth.count) ? depth[i] : .infinity
}
func shadowed(_ p: SIMD2<Float>, bias: Float) -> Bool {
    let s = dot2(p, light.perp), t = dot2(p, light.dir)
    return t - bias > lookup(s)      // farther than the stored depth by more than the bias
}
func slopeScaledBias(constant c: Float, k: Float, texel: Float, cosTheta: Float, maxTan: Float = 10) -> Float {
    let sinTheta = sqrtf(max(0, 1 - cosTheta * cosTheta))
    let tanTheta = min(maxTan, sinTheta / max(cosTheta, 1e-4))
    return c + k * texel * tanTheta
}
```

[shadow.metal](shadow.metal) shows the same in a fragment shader with `sample_compare` and a normal offset, plus the `setDepthBias` call for the depth pass. It is **not compile-checked**: the Metal toolchain was not installed where this was written, so treat it as a sketch.

## Pitfalls

1. **Tuning bias on one scene.** A value that works for the sun at noon fails at sunset (grazing angles). Use slope scaling and test at low sun angles.
2. **Bias in the wrong units.** Hardware `setDepthBias` is in depth-buffer units, a shader bias is usually in world or NDC units. Note which one you are tuning.
3. **PCF without raising the bias.** A soft edge appears together with faint hatching. The render shows that radius 1 needs about 3x the bias.
4. **Light frustum much bigger than needed.** One texel covers a big world size, so everything (acne, blur, bias) gets worse. Fit the light frustum to the visible casters and receivers.
5. **Light leaking at thin walls.** Depth bias bigger than the wall thickness lets light through. Thicken walls, or use normal offset.
6. **Shimmering shadows when the camera moves.** The map moves in sub-texel steps. Snap the light-space origin to whole texels.
7. **Inconsistent depth direction.** With reverse-Z (see [z-fighting-and-depth-precision](../z-fighting-and-depth-precision/README.md)) the comparison function flips (`greater_equal`), and a positive bias becomes negative.

## How we test it

```sh
swiftc -O Shadow.swift main.swift -o sh && ./sh
```

11 checks, all in a 2D side view with an analytic ground and wall so the answers are exact: acne count at bias 0; the bias that just removes acne equals `texel/2 * tan(theta)`; slope scaled bias removes all acne; its growth toward grazing angles and its clamp; the peter panning gap against `bias * cos(e)`; PCF producing partial values near the edge while one tap does not; and the shadow length behind the wall. Expected last line: `all checks PASS`.

Render: `python3 -B render.py` (numpy + Pillow); it ray-casts both the shadow map and the camera view, and reports the percentage of lit pixels that end up wrongly shadowed against a ray-traced reference (45% at bias 0, 0.4% with slope bias; the 0.4% floor is the reference differing at the shadow edge by a texel).

## Try this

1. In `main.swift` change the light to 10 degrees elevation and find the smallest `k` that still gives zero acne; compare to the theory `0.5`.
2. Replace nearest lookup with bilinear interpolation of the depths (not of the comparison results) and watch what happens to acne and edges. (Interpolating depth before comparing is a classic mistake.)
3. Implement normal offset in the 2D test (shift the fragment along the surface normal by `1.0 * texel * sin(theta)`) and compare the peter panning gap with the depth-bias version at equal acne-free settings.

Related: [lighting and shadows in the visuals chapter](../../../docs/04-visuals-lighting-effects.md), [materials and light cookbook](../../../docs/11-cookbook-materials-and-light.md).
