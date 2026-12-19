# Transparency sorting, alpha blending, premultiplied alpha

![wrong vs right order and the alpha halo](media/transparency.png)

*Top: three translucent discs drawn in the wrong order, sorted back to front, and with weighted blended OIT. Bottom: a 16x16 sprite magnified with bilinear filtering, straight alpha versus premultiplied alpha. Render: [render.py](render.py).*

## What it is

An opaque pixel can be drawn in any order, the depth buffer sorts it out. A translucent pixel is a blend `color = src * a + dst * (1 - a)`, and this blend **depends on what is already in the framebuffer**, so the draw order changes the picture. The three tools: sort translucent things back to front, use an order independent approximation, or choose blend math (premultiplied alpha) that does not misbehave when filtered.

## When to use / when not

Sorting: smoke, glass, UI-over-world, water surface, ghost characters, foliage cards with soft edges. Prefer **alpha test** (`discard` below a threshold) or **alpha to coverage** for hard-edged foliage: no sorting needed. Prefer **additive blending** for sparks, fire, glow: it is order independent (test 9), at the price of never darkening.

Weighted blended OIT (below) suits many overlapping small particles where exact order is invisible. It is a poor fit for a few big glass panes where color accuracy matters.

## How it works

**Over, straight alpha.** `out = src.rgb * src.a + dst.rgb * (1 - src.a)`. Test 1: 50% red over white is `(1, 0.5, 0.5)`. Test 2: red over green over white and green over red over white are different colors, so there is a right answer and a wrong one for the same set of objects. Back-to-front is right because light from far surfaces passes through near ones.

**Sorting.** Sort by view-space depth of each object's center (or a representative point), far first. Test 3 shows the sorted result is the same for any submission order, while the unsorted one differs. Limits of per-object sorting: **intersecting** surfaces and **large** surfaces have no single depth (a long water plane vs a ship), and a sort by center can disagree with per-pixel truth. Fixes: split big meshes, sort per particle, or render those with alpha test.

**Premultiplied alpha.** Store `rgb * a` in the texture and blend with `out = src + dst * (1 - src.a)`. Benefits:

1. Filtering is correct. A bilinear sample between an opaque red texel and a transparent texel whose *hidden* color is white gives a pinkish edge with straight alpha (test 6: the green channel differs, 0.5 vs 0.0, depending on hidden RGB). With premultiplied alpha the hidden color is 0 by construction and the edge is exactly 50% red (test 6b). You see the fringe in the lower row of the picture.
2. It is associative (test 4): `(a over b) over c == a over (b over c)`, so you can combine layers offline or in a different order of operations. Straight alpha is not.
3. One formula covers normal, additive (`src.a = 0`) and multiply-like blends.

**Weighted blended OIT** keeps two accumulation targets, `sum(color * a * w)`, `sum(a * w)` and a `revealage = product(1 - a)`, then composites once. `w` is a weight favoring near layers. It is order independent (test 8: identical results for all permutations) but only approximate: here within 0.14 of the exact sorted color for a 3 layer example.

| Method | Order needed | Correctness | Cost |
|---|---|---|---|
| Sort back to front + classic blend | yes (CPU sort) | exact per object | CPU sort, many draws |
| Alpha test / alpha to coverage | no | hard or dithered edge | cheap |
| Additive | no | glow only | cheap, can saturate |
| Weighted blended OIT | no | approximate | 2 extra render targets (guess: fine on A12+ with programmable blending, check memory) |
| Per-pixel linked lists / Apple tile shaders (imageblocks) | no | exact | heavy, advanced (guess: only for hero effects) |

## Code walk-through

The two blend functions and the OIT accumulation ([Blend.swift](Blend.swift)):

```swift
func overPremult(_ s: RGBA, _ d: RGBA) -> RGBA {
    RGBA(r: s.r + d.r * (1 - s.a), g: s.g + d.g * (1 - s.a), b: s.b + d.b * (1 - s.a), a: s.a + d.a * (1 - s.a))
}
func blendClassic(_ s: RGBA, onto d: RGBA) -> RGBA {
    RGBA(r: s.r * s.a + d.r * (1 - s.a), g: s.g * s.a + d.g * (1 - s.a), b: s.b * s.a + d.b * (1 - s.a), a: 1)
}

for l in layers {                                   // weighted blended OIT: any order
    let w = weight(l.depth, l.color.a)
    accum += SIMD3(l.color.r, l.color.g, l.color.b) * l.color.a * w
    accumA += l.color.a * w
    revealage *= (1 - l.color.a)
}
```

In Metal, premultiplied blending is: `sourceRGBBlendFactor = .one`, `destinationRGBBlendFactor = .oneMinusSourceAlpha` (same for alpha). Straight alpha is `.sourceAlpha` / `.oneMinusSourceAlpha`. For translucent geometry set `depthWriteEnabled = false` and keep the depth test on, after drawing all opaque objects.

## Pitfalls

1. **Writing depth for translucent objects.** The near layer then hides the far layers entirely. Depth test yes, depth write no.
2. **Texture exported with straight alpha, shader blending as premultiplied** (or vice versa). Symptoms: dark halos or bright halos. Decide once per project and convert at import.
3. **Mipmaps of straight alpha textures** darken or brighten edges at distance. Generate mips from premultiplied data.
4. **Sorting by the object's origin.** A big quad's origin may be behind a small one it covers. Use the center of its bounds along the view axis, or split it.
5. **Forgetting UI over 3D translucent.** UI is drawn last, unsorted among itself by design order, but must come after all world translucency.
6. **Mixing additive and alpha blended particles in one sorted list.** Additive ones do not need sorting, and placing them mid-list is wasteful. Draw them in their own pass.
7. **Fill-rate blowup.** Big translucent quads overlapping 10 times cost 10x pixels; see [overdraw-and-fillrate](../overdraw-and-fillrate/README.md).

## How we test it

```sh
swiftc -O Blend.swift main.swift -o tb && ./tb
```

13 checks: the 50% red numbers, non-commutativity, back-to-front sorting, associativity of premultiplied over, equality of the two blend forms on an opaque target, the hidden RGB leak, a premultiply round trip, order independence and accuracy of weighted blended OIT, and additive order independence. Expected last line: `all checks PASS`. Render: `python3 -B render.py` (numpy + Pillow); the bilinear filter is written by hand because Pillow premultiplies RGBA internally and would hide the bug.

## Try this

1. Make two big discs intersect in depth (one tilted) and show that sorting by center can fail for any submission order. What fixes it?
2. Change the OIT weight function to a constant and see how it turns into an average color; change it to a very steep falloff and compare to the sorted result.
3. Add `blendMultiply` (shadow decals, tinted glass: `dst * src.rgb`), prove it is order independent in a test, and render a stack of three tinted panes.

Related: [visuals chapter](../../../docs/04-visuals-lighting-effects.md).
