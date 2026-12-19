# Level of detail (LOD)

![LOD switching with and without hysteresis](media/lod-hysteresis.png)

*A camera walks away while bobbing. Top: object size on screen with the 0.30 / 0.10 / 0.03 thresholds (red). Middle: LOD flips 7 times. Bottom: with a 10% hysteresis band it switches once. Render: [render.py](render.py).*

## What it is

Level of detail means drawing a cheaper version of an object when it is small on screen: fewer triangles, simpler shader, no normal map, fewer bones. The skill here is the decision logic: pick a level from distance or from **screen size**, and use **hysteresis** so a level does not flicker when the camera hovers at the boundary.

## When to use / when not

Use when many objects have thousands of triangles or expensive shaders and you can see them far away (trees, rocks, characters in a crowd, vehicles). On a phone GPU, vertex work and pixel work both matter, and tiny triangles are especially wasteful (a GPU shades pixels in 2x2 quads, so a triangle smaller than a pixel still costs a quad).

Skip when the whole scene is a few objects close to the camera (a card game, a puzzle), when the mesh is already under about 300 triangles, or when you can solve it with a billboard or impostor from the start.

## How it works

**Screen fraction.** For a sphere of radius `r` at distance `d` with vertical fov `fovY`, the visible height at that distance is `2 d tan(fovY/2)`, so `fraction = 2r / (2 d tan(fovY/2))`. Example (test 1): `r=1`, `d=10`, fov 60 degrees: height 11.547, fraction 0.1732, about 17% of the screen height. Doubling distance halves it (test 2). Zooming in (smaller fov) raises it (test 3). Distance-only LOD ignores fov and object size, so a big boss and a small coin switch at the same distance; screen size treats them correctly, and your zoom or sniper-scope camera just works.

**Thresholds.** Pick them by the screen fraction where the cheaper mesh becomes indistinguishable. Starting point below (guess, tune by eye on device):

| LOD | Used when fraction is | Triangles (example) | Notes |
|---|---|---|---|
| 0 | at least 0.30 | 5000 | full shader |
| 1 | 0.10 to 0.30 | 1500 | |
| 2 | 0.03 to 0.10 | 400 | drop normal map, no secondary lights |
| 3 | below 0.03 | 100 | or impostor billboard |

Each step cuts triangles about 3 to 4x (guess). The budget test: 500 objects spread 20/60/120/300 over the levels cost 268,000 triangles instead of 2,500,000, about 9x fewer.

**Hysteresis.** Without it a camera bobbing around `0.30` flips LOD every few frames (107 flips in test 6 over 200 frames). With a relative band `h`, you leave level `i` when `s < t_i`, but only return when `s >= t_i * (1 + h)`. With `h = 0.10` the flip count falls to 1. Test 7 uses exact numbers: leave at 0.29, no return at 0.32, return at 0.331. Bigger `h` means fewer flips but keeps the expensive level slightly longer; 5 to 15% is a good range (guess).

**Cross-fade (optional).** Pops are the issue, hysteresis only reduces their count. For very visible pops, blend both levels across a short band, using `crossFade(s, start, end)` (test 9) as alpha, or dither-fade with a screen-door pattern so you avoid sorted transparency.

## Code walk-through

The selector, the entire idea ([Lod.swift](Lod.swift)):

```swift
mutating func update(screenFraction s: Float) -> Int {
    // go coarser while below the exit threshold of the current level
    while current < thresholds.count && s < thresholds[current] { current += 1 }
    // go finer while above the (raised) entry threshold of the level above
    while current > 0 && s >= thresholds[current - 1] * (1 + hysteresis) { current -= 1 }
    return current
}
```

It is stateful on purpose: the level depends on the previous level, which is what makes the band work. The `while` loops let a camera cut skip several levels at once (test 5). Keep one selector per object (a few bytes), and update it only every N frames for far objects.

## Pitfalls

1. **Stateless LOD with a hard threshold.** The classic popping flicker. Keep state per object.
2. **Distance LOD with a changing fov.** Aiming down a scope drops everything to LOD0 or leaves things blurry. Use screen fraction.
3. **Using the bounding sphere of the animated pose only.** Characters whose arms stretch out change size; use a conservative radius.
4. **Different silhouettes between levels.** The pop is visible even when triangle counts are fine. Keep silhouette and UV layout stable, reduce interior detail first.
5. **Switching material and mesh at different distances.** Do not change both at once: first drop the shader features (normal map, specular), later the mesh.
6. **Forgetting shadows.** The shadow pass can use a lower LOD than the main pass (nobody counts shadow triangles); keep its switching consistent so shadows do not shimmer.
7. **LOD decisions on the render thread for thousands of objects every frame.** Update far objects less often (every 4 to 8 frames; guess) and in a job.

## How we test it

```sh
swiftc -O Lod.swift main.swift -o lod && ./lod
```

15 checks: screen fraction values, monotonic behavior in distance and fov, level picking, multi-level jumps, popping counts with and without hysteresis, the exact band edges, distance LOD with hysteresis, cross-fade weights, and the triangle budget. Expected last line: `all checks PASS`. Render: `python3 -B render.py`.

## Try this

1. Add a `bias` (0.5 to 2.0) in `screenFraction` for a "quality setting" slider that scales how long levels hold, and check the triangle total changes monotonically.
2. Replace the `sin` wobble in test 6 with random noise of 3%, and find the smallest `hysteresis` that still gives at most 1 flip.
3. Implement a time based guard instead of a band: a level change is allowed only if the last change was at least 0.5 s ago. Compare it to hysteresis on the same camera path; which feels better when you walk slowly toward a boundary?

Related: [visuals and effects](../../../docs/04-visuals-lighting-effects.md) and [frame-budget](../frame-budget/README.md).
