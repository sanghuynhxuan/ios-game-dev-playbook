# Z-fighting and depth precision (reverse-Z)

![depth resolution and z-fighting](media/depth-resolution.png)

*Top: smallest depth difference the buffer can store, versus distance (the orange 24 bit line is hidden under the red float32 line, they coincide). Bottom: a decal 1 mm above a ground plane, camera 30 units high. Orange = correct, blue = wrong surface wins. Render: [render.py](render.py).*

## What it is

The depth buffer stores a number per pixel, and two surfaces whose stored numbers are equal (or swap randomly) flicker against each other: **z-fighting**. With the usual perspective projection the depth value is a hyperbola in distance, so almost all of the precision is spent near the camera and very little far away. **Reverse-Z** flips the range (near is 1, far is 0) and uses a float depth buffer, which cancels most of that imbalance.

## When to use / when not

Reverse-Z with a float depth format (`MTLPixelFormat.depth32Float`) is the default we recommend for any 3D game with a view distance beyond about 100 units, large worlds, or thin decals and layered surfaces. It costs nothing in speed on Apple GPUs and a depth32Float buffer is the same size as a 24 bit one in practice (guess: Apple GPUs may store depth32Float with more memory than depth16; measure if you are memory-bound).

For a small, close scene (a card table, a puzzle) the standard setup is fine, and the near and far choice below is enough.

## How it works

For distance `z` along the view direction, near `n`, far `f`:

* standard: `d = f (z - n) / (z (f - n))` (0 at near, 1 at far)
* reverse: `d = n (f - z) / (z (f - n))` (1 at near, 0 at far)
* reverse with infinite far plane: `d = n / z`

In clip space this is one row of the projection matrix: standard `z_clip = f/(n-f) * zView + n f/(n-f)`, reverse `z_clip = n/(f-n) * zView + n f/(f-n)`, with `w = -zView` (test 3 verifies both against the formulas).

**Why standard is bad.** With `n = 0.1`, `f = 1000`: at `z = 10` the depth is already 0.990, so 99% of the representable range covers the first 1% of the distance (test 2). The derivative is `dd/dz = f n / (z^2 (f - n))`, so the smallest distinguishable distance is `dz = step / (dd/dz)`, growing with `z^2`:

| Case | Resolution at z = 500 | At z = 1 | At z = 900 / z = 1 |
|---|---|---|---|
| standard, 24 bit unorm, near 0.1 | 0.149 units (test 4, measured 0.155) | 1.8e-7 | 810,000x worse |
| standard, 24 bit, near 0.01 | 1.49 units (10x worse) | | |
| standard, 16 bit | 257x coarser than 24 bit | | |
| standard, float32 | 0.149 (no gain: floats are densest near 0, depth is near 1 at the far end) | | |
| **reverse-Z, float32** | 1.8e-5 units (about 8000x better) | about 1e-8 | about 100x |

Z-fighting is a probability, not a switch. Test 8: two surfaces 0.05 apart at `z = 500` with 24 bit standard are told apart only 33% of the time (theory `gap / resolution = 0.336`), the rest is flicker; at `z = 20` it is 100%. Reverse-Z float: 100% at `z = 500`.

Practical rules:

| Rule | Why |
|---|---|
| Push **near** as far out as the game allows (0.1 to 0.5 for most; guess) | resolution is proportional to `1/n` for the standard layout (test 4: 10x) |
| Pull **far** in to what you need | much smaller effect than near, but it helps |
| Use reverse-Z + `depth32Float` | removes most of the problem |
| For tiny offsets (decals), use a depth bias or draw them with depth test `lessEqual` after the ground and no depth write | do not rely on float luck |

## Code walk-through

The three depth formulas and the resolution estimate ([Depth.swift](Depth.swift)):

```swift
func depthStandard(_ z: Float, near n: Float, far f: Float) -> Float { f * (z - n) / (z * (f - n)) }
func depthReverse(_ z: Float, near n: Float, far f: Float) -> Float { n * (f - z) / (z * (f - n)) }
func depthReverseInfinite(_ z: Float, near n: Float) -> Float { n / z }

func derivativeStandard(_ z: Float, near n: Float, far f: Float) -> Float { f * n / (z * z * (f - n)) }
func resolutionUnorm(_ z: Float, bits: Int, near n: Float, far f: Float) -> Float {
    (1 / Float((1 << bits) - 1)) / derivativeStandard(z, near: n, far: f)
}
func resolutionFloatReverse(_ z: Float, near n: Float, far: Float) -> Float {
    depthReverse(z, near: n, far: f).ulp / derivativeStandard(z, near: n, far: f)
}
```

On the CPU side of a Metal renderer, reverse-Z means four changes: build the projection with the reverse row above, clear depth to `0.0`, set `depthCompareFunction = .greater` (or `.greaterEqual`), and use `.depth32Float`. [Depth.swift](Depth.swift) is CPU-only maths; there is no shader file for this skill because no shader code changes.

## Pitfalls

1. **Clearing to 1.0 after switching to reverse-Z.** Nothing draws. Clear to 0.
2. **Forgetting the compare function flip** in every pass (shadow maps, depth prepass, UI that depth-tests).
3. **Shadow map bias sign.** With reverse-Z the bias direction flips; see [shadow-mapping-bias](../shadow-mapping-bias/README.md).
4. **Reading the depth in a shader as "linear-ish".** Reconstructing view-space z from a reverse depth uses `z = n f / (n + d (f - n))`-style formulas, not the standard inverse; derive it from your matrix row.
5. **Believing float depth alone fixes it.** Standard layout with a float buffer gains nothing (test 5, row "standard float32"). The flip is what makes floats pay off.
6. **Near plane of 0.001 "to be safe".** It makes the far half of the scene fight. If the camera clips into walls, fix collision and camera radius instead.
7. **Coplanar geometry from your own content.** Two meshes at the exact same height will fight even in reverse-Z (the values are equal). Offset them, or merge them.

## How we test it

```sh
swiftc -O Depth.swift main.swift -o dp && ./dp
```

15 checks: endpoints of both layouts, the 99% range used by `z = 10`, matrix rows against formulas, the 24 bit resolution at `z = 500` (0.149), the near plane scaling (10x), 16 versus 24 bit (257x), reverse versus standard float (8192x), resolution growth with distance, an empirical measurement (count the changes over a span and compare to the analytic value), the z-fight probability, and the infinite far form. Expected last line: `all checks PASS`.

Render: `python3 -B render.py` (numpy + Pillow). The decal render uses a slightly rolled camera so the flicker forms diagonal bands like in a real game.

## Try this

1. Change `near` in the render from 0.1 to 0.5 and 2.0 and find at which near value the 24 bit panel stops fighting for a 1 mm decal (compute `z` where `resolution = gap * z / h`).
2. Add `bits: 32` unorm (as if depth32 were fixed point) to the plot to see that fixed point 32 bit is about 256x better than 24 bit but still `z^2`.
3. Implement `linearizeDepthReverse(d, n, f)` and test it round-trips `depthReverse` for 50 values of `z`.

Related: [visuals chapter](../../../docs/04-visuals-lighting-effects.md).
