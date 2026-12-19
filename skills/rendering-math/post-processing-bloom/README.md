# Post-processing bloom

![HDR scene, bright pass, blur chain, composite](media/bloom.png)

*CPU reference: (1) HDR scene clipped to display range, (2) bright pass, (3) 4 level blurred chain, (4) additive composite, (5) tone mapped. Render: [render.py](render.py).*

## What it is

Bloom makes bright things glow: keep only the very bright pixels (bright pass), blur them, add the blur back on top of the scene. It only looks right if lights are brighter than white in an **HDR** (16 bit float) render target; clamped 0..1 values have no "extra" light to spread.

## When to use / when not

Use for neon, magic, fire, sparks, UI glow, sun glints. Do not use as a blanket "make it pretty" pass on an already bright scene (it washes out), and watch the cost on older phones: each blurred level is a full screen pass (see [frame-budget](../frame-budget/README.md) and [overdraw-and-fillrate](../overdraw-and-fillrate/README.md)). For a few glowing sprites, a baked additive halo sprite is far cheaper.

## How it works

1. **Render in HDR.** Pixel format `.rgba16Float`. A lamp is 14.0, white paper is 0.8.
2. **Bright pass with a soft knee.** `lum = max(r,g,b)`; `soft = clamp(lum - t + k, 0, 2k)^2 / (4k)`; keep `max(soft, lum - t) / lum` of the colour (hue preserved). Below `t - k` nothing passes; above `t` only the excess does (test: 4.0 becomes 3.0 for t = 1). The knee removes the hard edge that makes glow pop on and off as an object brightens.
3. **Blur.** A 2D Gaussian is separable: two 1D passes cost `2 (2r+1)` taps instead of `(2r+1)^2` (test: 26 versus 169 for r = 6). The kernel is normalized so the energy is conserved (test 7: 100 in, 100 out). To get a big radius cheaply, blur a **chain** of half resolution images (this render uses 4 levels) and sum them: wide, soft glow for the cost of about 1.33 extra full screen passes (geometric series, guessed from the texel counts).
4. **Composite additively** in linear HDR: `out = scene + glow * intensity`.
5. **Tone map once**, at the end (Reinhard `c/(c+1)` or an ACES fit), then gamma.

| Parameter | Typical | Effect |
|---|---|---|
| threshold | 1.0 | lower: more things glow |
| knee | 0.2 to 0.5 (guess) | softer onset |
| sigma / levels | 2 to 4 px x 4 levels | glow radius |
| intensity | 0.5 to 2 | strength, scene dependent |

## Code walk-through

From [Bloom.swift](Bloom.swift):

```swift
func brightPass(_ c: RGB, threshold: Float, knee: Float) -> RGB {
    let lum = max(c.x, c.y, c.z)
    var soft = min(max(lum - threshold + knee, 0), 2 * knee)
    soft = knee > 0 ? soft * soft / (4 * knee + 1e-5) : 0
    let contribution = max(soft, lum - threshold) / max(lum, 1e-5)
    return c * max(contribution, 0)
}

func bloom(_ img: HDRImage, threshold: Float, knee: Float, radius: Int, sigma: Float, intensity: Float) -> HDRImage {
    var bright = img
    for i in 0..<bright.px.count { bright.px[i] = brightPass(bright.px[i], threshold: threshold, knee: knee) }
    let glow = blur(bright, kernel: gaussianKernel(radius: radius, sigma: sigma))
    var out = img
    for i in 0..<out.px.count { out.px[i] += glow.px[i] * intensity }
    return out
}
```

[bloom.metal](bloom.metal) holds the GPU version (bright pass kernel, 9 tap linear-sampling blur, composite with an ACES fit). It is **not compile-checked**: the Metal toolchain was missing on the author's machine.

## Pitfalls

1. **Clamped (8 bit) render target.** No HDR means no bloom; the glow is just a grey haze.
2. **Blurring before the bright pass,** or thresholding after tone mapping: everything glows.
3. **Fireflies:** one super bright pixel (value 1000) flickers and shimmers as it moves across texels. Clamp the bright pass input (for example to 20) or use a 13 tap downsample with weights.
4. **Blur radius in pixels, not screen fractions:** the glow shrinks on higher resolution phones. Scale by height.
5. **Tone mapping before compositing** darkens the glow and loses the HDR advantage.
6. **Full resolution blur** is slow; always downsample first.
7. **Bloom on UI text:** render UI after the post chain.

## How we test it

```sh
swiftc -O Bloom.swift main.swift -o bl && ./bl
```

15 checks: kernel normalization and symmetry, threshold regions, monotonic response, flat image invariance, energy conservation, falloff, symmetry, halo, far pixels untouched, bounded added light, clamp versus tone map, tap counts. Expected last line: `all checks PASS`. Render: `python3 -B render.py`.

## Try this

1. Set the knee to 0 and animate a light from 0.5 to 2.0: see the pop, then restore 0.3.
2. Use 2 levels instead of 4 and compare the look and cost.
3. Swap Reinhard for the ACES fit and see how saturated colours (the magenta light) shift.

Related: [docs/04-visuals-lighting-effects.md](../../../docs/04-visuals-lighting-effects.md).
