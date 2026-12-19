# Frustum culling

![top-down culling diagram](media/culling-topdown.png)

*Top-down diagram: green = fully inside, orange = intersecting (still drawn), gray = skipped. Render: [render.py](render.py).*

## What it is

The camera sees a truncated pyramid (the frustum) bounded by six planes: left, right, bottom, top, near, far. Frustum culling skips draw calls for objects whose bounds lie fully outside it. It is the cheapest big win in a 3D scene: no GPU work, no vertex fetch, no state changes for things behind you or off to the side.

## When to use / when not

Use when the world is bigger than the screen (open levels, forests, towns, any scene with more than about a few hundred objects). Typical result: half or more of the objects are dropped when the camera looks along the scene.

Skip for tiny scenes (a menu with 20 objects), for objects that are always on screen (the player, the sky), and when the test costs more than the draw (for 1 to 2 triangles, a GPU can draw faster than you can test; instance or batch those, see [gpu-instancing-and-batching](../gpu-instancing-and-batching/README.md)). Frustum culling does not remove things hidden behind walls; that is occlusion culling, a different tool.

## How it works

**Plane extraction (Gribb-Hartmann).** A point is inside the frustum when its clip coordinates satisfy `-w <= x <= w`, `-w <= y <= w`, `0 <= z <= w` (the Metal depth range; OpenGL uses `-w <= z`). Let `r0..r3` be the rows of `M = projection * view`. Each condition is a plane:

| Plane | Condition | Row combination |
|---|---|---|
| left | `x + w >= 0` | `r3 + r0` |
| right | `w - x >= 0` | `r3 - r0` |
| bottom | `y + w >= 0` | `r3 + r1` |
| top | `w - y >= 0` | `r3 - r1` |
| near (Metal, z in 0..w) | `z >= 0` | `r2` |
| far | `w - z >= 0` | `r3 - r2` |

Divide each plane by `length(xyz)` so the signed distance is in world units.

**Sphere test.** `dist = n . c + d`. If `dist < -r` for any plane: outside (stop). If `|dist| < r` for any plane: intersecting. Otherwise inside. Worked numbers (test 5 to 7): 90 degree fov, near 1, far 100. At depth 50 the half width is 50, so a sphere at x=55 is outside for r=2 and intersecting for r=10.

**AABB test.** For a box with center `c` and half extents `e`, the box's radius along a plane normal is `r = e.x*|n.x| + e.y*|n.y| + e.z*|n.z|`, then the same three-way test. This is exact per plane but conservative overall: a box beyond a frustum corner can pass every single plane test. The test measures 0.27% such false positives on 3000 random boxes and 0 false negatives (a false negative would be a visible object popping out).

**Cost model (measured by test 10):** 961 spheres cost 3846 plane tests, about 4 per object instead of 6, because most outside objects fail the first plane or two. A sphere test is roughly 6 dot products (about 30 flops), so 10,000 objects is about 0.3 million flops: far below 1 ms on any iPhone (guess, not measured here).

| Choice | Use | Note |
|---|---|---|
| Bounding sphere | default | cheapest, fits round things |
| AABB | long thin objects (fences, walls) | spheres are too loose there |
| Test order | put the planes most likely to reject first (side planes, then far) | tiny gain |
| Hierarchy | grid or BVH, test cells first | turns O(n) into roughly O(visible) for big worlds |
| Inside result | skip testing children | the "inside" state exists for this |

## Code walk-through

Plane extraction and the sphere test ([Frustum.swift](Frustum.swift)):

```swift
init(viewProjection m: Mat4) {
    func row(_ i: Int) -> SIMD4<Float> { SIMD4(m.columns.0[i], m.columns.1[i], m.columns.2[i], m.columns.3[i]) }
    let r0 = row(0), r1 = row(1), r2 = row(2), r3 = row(3)
    let raw = [r3 + r0, r3 - r0, r3 + r1, r3 - r1, r2, r3 - r2]   // L R B T N F
    planes = raw.map { v in
        let l = simd_length(SIMD3(v.x, v.y, v.z))
        return Plane(n: SIMD3(v.x, v.y, v.z) / l, d: v.w / l)
    }
}

func test(center c: SIMD3<Float>, radius r: Float) -> Visibility {
    var result = Visibility.inside
    for p in planes {
        let dist = p.distance(c)
        if dist < -r { return .outside }      // fully behind one plane: early out
        if dist < r { result = .intersecting }
    }
    return result
}
```

simd matrices are column-major: `m.columns.k[i]` is column k, row i, so a row is gathered across the four columns. [cull.metal](cull.metal) shows the same test as a compute kernel (one thread per instance, atomic counter for the output). That file is **not compile-checked**: the Metal toolchain was not installed on the machine where this was written.

## Pitfalls

1. **Wrong near plane for Metal.** With depth in 0..1 the near plane is `r2`, not `r3 + r2` (that is the OpenGL form). Symptom: objects slightly behind the camera are still drawn.
2. **Not normalizing the planes.** Distances are then scaled by an unknown factor and `dist < -r` is wrong. Normalize once per frame.
3. **Bounding sphere ignores scale and rotation.** Transform the center by the world matrix and multiply the radius by the largest scale axis; an AABB under rotation must be re-fitted (or use the 8 corners).
4. **Row vs column confusion.** Gathering rows from a column-major matrix by `m.columns.i` gives the transposed planes, which still look plausible until the camera rotates.
5. **Culling shadow casters with the camera frustum.** An object off screen can still cast a shadow into view. Use a separate frustum (the light's) for the shadow pass.
6. **Culling by the object's pivot instead of its bounds.** Large objects pop out at the screen edge. Always use bounds.
7. **Skinned or vertex-animated meshes.** Their real bounds move; use a generous bound that covers the animation, or a stored per-clip bound.

## How we test it

```sh
swiftc -O Frustum.swift main.swift -o fc && ./fc
```

13 checks: unit normals; points inside, outside the sides, closer than near, beyond far, behind the camera; sphere states near the near, right and far planes; an exact count (961 spheres on a grid, closed form says 441 visible, the code agrees); the same grid behind the camera gives 0; plane-test counts with early out; and a randomized AABB property test (0 false negatives, low false positives). Expected last line: `all checks PASS`.

Render: `python3 -B render.py` (numpy + Pillow) draws the 2D version of the same idea.

## Try this

1. Add a fifth state: return the index of the plane that rejected the object, and cache it per object (temporal coherence: test that plane first next frame). Count how many plane tests you save.
2. Change fov from 90 to 60 degrees and predict the grid count at z=-10 from the closed form `|x| <= 10 * tan(fov/2)/1 + r / cos(...)`; then check with the code. (Half width at depth z is `z * tan(fovX/2)`.)
3. Build a 16x16 grid of cells, test cells first, and only then test the objects inside visible cells. Compare the total number of sphere tests.

Related: [visuals and lighting](../../../docs/04-visuals-lighting-effects.md).
