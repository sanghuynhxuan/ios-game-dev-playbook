# Texture atlas packing

![shelf vs maxrects, and the seam fix](media/atlas-and-seams.png)

*Top: the same 46 sprites (mixed squares plus thin strips) packed into a 226x226 atlas three ways. Bottom: why padding and edge bleed matter. Render: [render.py](render.py).*

## What it is

A texture atlas is one big texture holding many small images (sprites, UI icons, tiles). One texture means one bind, so hundreds of sprites can share a single draw call (see [gpu-instancing-and-batching](../gpu-instancing-and-batching/README.md)). The work is (1) **packing** the rectangles with little waste and (2) **padding** them so filtering never reads a neighbor.

## When to use / when not

Use for 2D sprites, UI, particles, decals, small props, and any set of small textures that are drawn together. Not for big hero textures (they fill their own texture anyway), for textures that repeat (tiling needs the whole texture to wrap; use a texture array instead), or when sprites stream in and out at runtime (use a texture array or a sparse/virtual texture; a static atlas is built offline).

## How it works

**Two packers**, both in [Atlas.swift](Atlas.swift):

* **Shelf**: fill rows left to right; a new row starts when the current one is full. Fast and simple, but waste grows if sprites are in random order, because each shelf takes the height of its first sprite.
* **MaxRects (best short side fit)**: keep a list of free rectangles; put the new sprite where the leftover short side is smallest; split every free rectangle the sprite touches and drop free rectangles contained in others. Slower (quadratic in the free list) but the packing is tighter for mixed shapes.

Measured on 150 random sprites (8 to 59 texels per side, padding 2), see `main.swift`:

| Packer | Smallest power-of-two atlas that fits all 150 |
|---|---|
| Shelf, input order | 1024 |
| MaxRects, input order | 512 |

And on a 256x256 atlas without padding (utilization of the placed sprites): shelf unsorted 74%, shelf sorted by height 97%, maxrects sorted by height 96% (test 8 prints this). The lesson: **sorting matters more than the algorithm** for compact random rectangles; MaxRects pulls ahead when shapes are mixed (the render above has thin strips: shelf sorted places 43 of 46 sprites, maxrects 46 of 46, shelf in input order only 28). Always sort by height or area before packing.

**Padding and bleed.** The GPU filters bilinearly: a sample at the sprite's left edge averages that texel with the one to its left. Test 14 computes it: with the neighbor (green) touching a red sprite, the red channel at the edge is 127.5 instead of 255. The fix is a ring of `padding` texels around each sprite filled with a copy of the sprite's own edge pixels (extrusion, also called bleed). Then the filter reads red on both sides and the result is exactly 255.

| Situation | Padding (texels) | Why |
|---|---|---|
| Point filter, no mipmaps | 0 to 1 | no neighbor reads |
| Bilinear, no mipmaps | 1 | one texel ring |
| Mipmapped atlas | `2^L` for the last good mip level `L` (guess: 4 for two levels) | at level `L` a texel covers `2^L` source texels |
| Anisotropic filtering | add 2 more (guess) | wider footprint |

**Premultiplied alpha:** bleed the color of the edge pixel, and if the edge is transparent, bleed an RGB that matches the nearby visible color (or use premultiplied alpha, see [transparency-sorting](../transparency-sorting/README.md)), otherwise you get dark or white halos.

## Code walk-through

MaxRects insert, the core 20 lines ([Atlas.swift](Atlas.swift)):

```swift
for f in free where pw <= f.w && ph <= f.h {
    let dx = f.w - pw, dy = f.h - ph
    let short = min(dx, dy), long = max(dx, dy)
    if short < bestShort || (short == bestShort && long < bestLong) {
        best = IRect(x: f.x, y: f.y, w: pw, h: ph); bestShort = short; bestLong = long
    }
}
guard let placed = best else { return nil }
var next: [IRect] = []
for f in free {
    guard f.intersects(placed) else { next.append(f); continue }
    if placed.y > f.y { next.append(IRect(x: f.x, y: f.y, w: f.w, h: placed.y - f.y)) }
    if placed.bottom < f.bottom { next.append(IRect(x: f.x, y: placed.bottom, w: f.w, h: f.bottom - placed.bottom)) }
    if placed.x > f.x { next.append(IRect(x: f.x, y: f.y, w: placed.x - f.x, h: f.h)) }
    if placed.right < f.right { next.append(IRect(x: placed.right, y: f.y, w: f.right - placed.right, h: f.h)) }
}
```

Edge extrusion is one clamp:

```swift
for y in -padding..<(sprite.h + padding) {
    for x in -padding..<(sprite.w + padding) {
        let sx = min(max(x, 0), sprite.w - 1), sy = min(max(y, 0), sprite.h - 1)   // clamp = bleed
        atlas[r.x + x, r.y + y] = sprite[sx, sy]
    }
}
```

## Pitfalls

1. **Padding in the packer but no bleed in the pixels.** Transparent padding still leaks the neighbor's color at mip levels. Copy edge pixels.
2. **Not accounting for padding in UVs.** UVs must point at the inner rectangle, not the padded one. The packer here returns the inner rect.
3. **Atlas bigger than the device allows.** iPhones support at least 8192 or 16384 per side depending on GPU family (check `MTLDevice` feature tables); memory is the real limit: a 4096x4096 RGBA8 atlas is 64 MB (86 MB with mips). Use ASTC compression for sprites (guess: 4x4 is 8 bits per texel, 8x8 is 2 bits).
4. **Packing order depends on input order.** Sort deterministically (by area, then by name) or your atlas changes between builds and every cached UV breaks.
5. **Rotating sprites to save space** forces shaders to unrotate UVs; only do it if the sprite renderer supports it.
6. **Mixing sRGB and linear data** (color and masks) in one atlas gives wrong gamma for one of them. Separate atlases.
7. **Dynamic atlases without eviction.** A runtime atlas that only grows fills up in a long session. Plan for a reset at level change.

## How we test it

```sh
swiftc -O Atlas.swift main.swift -o atlas && ./atlas
```

15 checks. For both packers: all 150 sprites fit, everything is inside the atlas including padding, and no two sprites come closer than the padding. Then: smallest-fitting atlas comparison, sort-order utilization, an exact fit (four 32x32 in 64x64, the fifth returns nil), determinism, the bilinear seam leak (127.5), and the clean edge after padding plus bleed. Expected last line: `all checks PASS`. Render: `python3 -B render.py` (numpy + Pillow; its packers are an independent Python version of the same two algorithms).

## Try this

1. Add `insert(w:h:allowRotate:)` to MaxRects that also tries the 90 degree rotated rectangle and reports a `rotated` flag. How much smaller does the 150-sprite atlas get?
2. Change `padding` from 0 to 4 and plot utilization against padding for 16 px sprites and for 64 px sprites. Small sprites pay much more for padding (a 16 px sprite with 4 px padding wastes more than half of its area).
3. Build a 4-level mip chain of the padded atlas by box filtering, and measure the largest color leak at each level for `padding = 1, 2, 4, 8`.

Related: [visual cookbook](../../../docs/04-visuals-lighting-effects.md).
