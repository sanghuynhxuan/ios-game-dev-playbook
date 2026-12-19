# Procedural noise

![contact sheet of six noises](media/noise-sheet.png)

*Six noises, CPU reference render using the same hash and maths as [Noise.swift](Noise.swift). Render: [render.py](render.py).*

## What it is

Noise is a smooth, repeatable pseudo random function of position. You use it for terrain heights, clouds, water, dissolve effects, wobble, camouflage patterns and texture variation, with no stored data: `value = noise(x, y, seed)`.

## When to use / when not

Use when you need infinite variety from a seed (levels, planets), animated organic motion (sample with time as a third coordinate), or texture detail without memory. Not when you need an exact art directed look (paint it), or white noise (plain random numbers, a hash is enough; see the first row below).

## How it works

All noises start from an **integer hash** of the lattice cell (so there is no state and no `Float` random, results are identical on every device and in shaders). Different `seed` values give different fields (test 3).

| Noise | Idea | Range here | Look |
|---|---|---|---|
| value | random value at each lattice point, smooth interpolation | 0 to 1 | blocky, grid-aligned blobs |
| perlin (gradient) | random gradient at each lattice point, dot with offset, interpolate | about -0.9 to 0.9 (scaled by 1.414) | rounder, zero at lattice points (test 7) |
| simplex | triangle lattice, 3 corners, radial falloff | about -0.7 to 0.7 with unit gradients (the classic factor 70 assumes longer gradients, guess) | fewer axis artifacts |
| fBm | sum octaves: `frequency *= lacunarity (2)`, `amplitude *= gain (0.5)` | normalized by the amplitude sum | clouds, mountains |
| domain warp | `fbm(p + k * fbm(p + offsets))` | | marble, flowing liquid |
| ridged | `1 - abs(noise)` then square | | veins, ridges, lightning |

**Fade curve.** Interpolation uses the quintic `6t^5 - 15t^4 + 10t^3` which has zero first and second derivative at cell borders. The older cubic `3t^2 - 2t^3` leaves visible creases in lighting derived from the noise. Test 9 checks there is no seam at a cell border; test 8 checks continuity.

**fBm tuning (typical values; look is subjective).** 4 to 6 octaves for clouds; gain 0.5 is "natural" (about 1/f), gain 0.6 to 0.7 is rougher; lacunarity 2.0 exactly makes octaves line up in a visible way, 1.9 to 2.1 hides it. Each octave costs one full noise evaluation, so 5 octaves with a 3 level warp is about 30 noise calls per pixel: fine for a one time texture bake, costly per frame on a phone (see [frame-budget](../frame-budget/README.md)).

**Tileable.** Wrap the lattice coordinates with `mod period` so the texture repeats (the last check shows `tileableValue` with period 4).

## Code walk-through

```swift
@inline(__always) func hash2(_ x: Int32, _ y: Int32, seed: UInt32) -> UInt32 {
    var h = UInt32(bitPattern: x) &* 0x27d4eb2d ^ UInt32(bitPattern: y) &* 0x165667b1 ^ seed &* 0x9e3779b1
    h ^= h >> 15; h = h &* 0x85ebca6b
    h ^= h >> 13; h = h &* 0xc2b2ae35
    h ^= h >> 16
    return h
}

func fbm(_ x: Float, _ y: Float, octaves: Int = 5, lacunarity: Float = 2, gain: Float = 0.5, seed: UInt32 = 0,
         base: (Float, Float, UInt32) -> Float = { perlin($0, $1, seed: $2) }) -> Float {
    var amp: Float = 1, freq: Float = 1, sum: Float = 0, norm: Float = 0
    for o in 0..<octaves {
        sum += amp * base(x * freq, y * freq, seed &+ UInt32(o) &* 101)   // new seed per octave: no alignment
        norm += amp
        amp *= gain; freq *= lacunarity
    }
    return sum / norm
}
```

[noise.metal](noise.metal) ports value noise and fBm to a compute kernel. It is **not compile-checked** (Metal toolchain missing on the author's machine).

## Pitfalls

1. **Float coordinates far from zero** lose precision: noise gets blocky at x around 100,000. Wrap or use an offset per chunk.
2. **Same seed in every octave** makes octaves correlate and shows grid alignment. Offset the seed per octave (as above).
3. **Assuming a range.** Perlin and simplex do not reach exactly -1 and 1; measure and remap (tests 4 to 6 print the real ranges).
4. **Value noise for terrain** shows square-ish features; use gradient noise.
5. **Using the sign of `Int32` modulo:** `%` of negative numbers is negative; wrap with `((a % p) + p) % p` as in `tileableValue`.
6. **Hash quality:** `sin(dot(p, k)) * 43758.5` style shader hashes differ between GPUs; an integer hash is portable.
7. **Per-frame evaluation cost:** bake to a texture and scroll it when you can.

## How we test it

```sh
swiftc -O Noise.swift main.swift -o nz && ./nz
```

14 checks: determinism, hash separation, seeds, ranges of value/perlin/simplex/fBm/warp, zero at lattice points, continuity, no seam, octave detail, tiling. Expected last line: `all checks PASS`. Render: `python3 -B render.py`.

## Try this

1. Change `gain` to 0.7 and `octaves` to 8: how much rougher, and what happens to cost?
2. Add time as a third argument by blending two 2D slices, and animate fire.
3. Write `tileableValue` for fBm and check the seam in a 2x2 tiled preview.

Related: [docs/11-cookbook-materials-and-light.md](../../../docs/11-cookbook-materials-and-light.md), [docs/04-visuals-lighting-effects.md](../../../docs/04-visuals-lighting-effects.md).
