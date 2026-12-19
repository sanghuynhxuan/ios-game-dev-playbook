# Overdraw and fillrate

![overdraw heat map](media/overdraw-heatmap.png)

*A CPU scene: sky, ground, 14 big background layers, 25 sprites, 70 smoke particles, 3 UI panels. Left: the scene. Middle: fragments shaded per pixel when opaque layers are submitted back to front. Right: after sorting opaque draws near to far. The smoke cluster is a hot spot either way. Render: [render.py](render.py).*

## What it is

**Overdraw** is how many times a pixel is shaded per frame. **Fillrate** is how many pixels per second the GPU can shade and write. When overdraw times resolution is too high, the fragment stage is the bottleneck: the frame time goes up with the number of covered pixels, not with the number of triangles. A full-screen layer on a 1179x2556 iPhone screen is about 3 million pixels (an iPhone with that panel size; other models differ).

## When to use / when not

Look at overdraw when the frame time scales with resolution (try rendering at 0.7x scale: if time drops by about half, you are fragment bound), with lots of particles, big UI panels, layered 2D parallax, full-screen post effects, or translucent water and fog. If instead the time scales with object count or vertex count, you are vertex or CPU bound and this page is not your problem.

## How it works

The test model in [Overdraw.swift](Overdraw.swift) counts fragment shader invocations for four pipelines.

| Pipeline | What happens to opaque fragments | What happens to blended fragments |
|---|---|---|
| No early-z (shader writes depth or uses discard) | every covered fragment is shaded | every covered fragment is shaded |
| Early-z, opaque in submission order | shaded if nearer than what is stored so far | after opaque, shaded if nearer than final opaque depth |
| Early-z, opaque sorted near to far | each pixel shaded once (nothing passes behind) | same |
| Tile based deferred (Apple GPUs) | hardware resolves visibility per tile: shaded once per pixel regardless of order | still shaded for each layer, in order |

Numbers from `main.swift` on a 64x48 target: 10 full-screen opaque layers submitted back to front cost 10x the area without sorting (tests 2) and 1x with sorting or on a tile deferred pipeline. 10 blended layers cost 10x in **all** pipelines (test 4). 100 stacked 32x32 particles cost 102,400 fragments for a 1,024 pixel area: overdraw factor 100 (test 6). Halving the width and the height of the particles cuts the cost to a quarter (test 8): fill cost follows area, not quad count.

Why Apple GPUs differ: they render in small on-chip tiles. Opaque visibility is resolved per tile before shading, so the classic "sort opaque front to back" win is mostly built in. Alpha blended and alpha tested/discard geometry is where you still pay (alpha test defeats the hidden surface removal for that draw, because visibility cannot be known before the shader runs; guess for details, measure on device).

**Cost model.** `time = shadedPixels * flopsPerPixel / throughput`. With 6 million shaded pixels (3M pixels, overdraw 2), 100 flops per pixel and a throughput of 1000 GFLOPS (this throughput is a guess, use the number you measure) the fragment stage takes 0.6 ms (test 9). Add bandwidth: every blended RGBA8 pixel is an 8 byte read plus write against the target (test 9: 1 million blended pixels = 8 MB); on a tile GPU the target stays in tile memory so this traffic is cheap, until a pass boundary resolves it.

| Tip | Effect |
|---|---|
| Shrink translucent quads to the visible shape (trim transparent texture area, use a mesh instead of a quad) | fewer wasted pixels, often 30 to 60% less for smoke (guess) |
| Fewer, larger-lifetime particles with bigger, softer sprites does NOT help: area is what costs | fewer and smaller is better |
| Draw opaque first, front to back; translucent last, back to front | early-z and sorting |
| Avoid `discard` in opaque shaders where an alpha-tested texture is not needed | keeps hidden surface removal working |
| Render particles and fog at half resolution, upsample | quarter of the pixels, but watch the edge artifacts |
| Cull and merge UI layers; avoid full-screen translucent overlays that are barely visible | each one is a full-screen blend |
| Heavy post effects: use fewer, wider passes and lower resolution intermediates | see [post-processing-bloom](../post-processing-bloom/README.md) |

## Code walk-through

The simulation loop, one pixel at a time ([Overdraw.swift](Overdraw.swift)); it is deliberately slow and obvious:

```swift
case .earlyZSubmitOrder, .earlyZFrontToBack:
    for q in order where q.covers(px, py) { any = true; if q.depth < z { z = q.depth; st.heat[i] += 1 } }
    for q in blended where q.covers(px, py) { any = true; if q.depth < z { st.heat[i] += 1 } }
case .tileDeferred:
    for q in opaque where q.covers(px, py) { any = true; z = min(z, q.depth) }
    if z < .infinity { st.heat[i] += 1 }
    for q in blended where q.covers(px, py) { any = true; if q.depth < z { st.heat[i] += 1 } }
```

`ShadeStats.heat` is the per-pixel shaded count that `render.py` colors. To measure the same thing on a device, use the Metal debugger's overdraw view or the GPU counters in Instruments; this skill gives you the model to predict and sanity check those numbers.

## Pitfalls

1. **Judging by triangle count.** A 2-triangle full-screen glow can cost more than a 50,000 triangle mesh.
2. **Large soft particles.** One 400x400 smoke puff is 160,000 pixels; 20 of them are 3.2 million fragments, a full screen of blending, from a single effect.
3. **Invisible overdraw.** Full-screen UI containers with alpha 0.01, fade-out layers that stay in the tree at alpha 0, and cameras rendering unseen layers still cost.
4. **Opaque sprites drawn with blending "because it has soft edges."** Use alpha test or a mesh that hugs the shape, and make the interior opaque.
5. **Measuring in the simulator or on a fast phone only.** Fillrate problems show up on older or throttled devices; see [frame-budget](../frame-budget/README.md).
6. **Retina scale.** Rendering at the full native scale on the biggest phones is rarely needed for 3D (guess: 0.75x to 0.85x is often not noticeable); check with a screenshot comparison.
7. **Sorting translucent by distance inside a huge cluster** does not reduce overdraw, only fixes the look.

## How we test it

```sh
swiftc -O Overdraw.swift main.swift -o od && ./od
```

11 checks: single quad parity across pipelines; the back-to-front worst case, the sorted and tile deferred best case; submission in good order; blended layers (always paid); a blended layer behind an opaque one; the particle stack overdraw factor; heat map total equals the shaded count; area scaling; and the time and traffic formulas. Expected last line: `all checks PASS`.

Render (`python3 -B render.py`, numpy + Pillow) uses the same rules vectorized over rectangles and prints the average fragments per covered pixel (7.4 unsorted versus 4.2 sorted).

## Try this

1. Add `alphaTested` to `Quad`: its fragments are always shaded (hidden surface removal cannot skip them) but they do write depth. Compare the cost of 20 stacked alpha tested sprites with 20 opaque ones.
2. Replace the particle clustering in `render.py` with a ring of particles and see how the hot spot area changes while the number of particles stays at 70.
3. Make the particles half resolution: count their fragments as `area / 4` and add one full-screen upsample blend. At what particle count does the half resolution trick break even?

Related: [transparency-sorting](../transparency-sorting/README.md), [visuals chapter](../../../docs/04-visuals-lighting-effects.md).
