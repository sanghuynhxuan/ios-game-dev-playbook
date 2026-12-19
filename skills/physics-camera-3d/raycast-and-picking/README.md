# Raycast and 3D Screen-Space Picking

![3D Raycast and Screen-Space Picking](media/picking.png)

## What it is

A dependency-free Swift (`simd`) raycasting and screen-to-world picking pipeline built for Metal's coordinate conventions (top-left pixel origin, NDC `z` in `[0, 1]`). It converts a touch or cursor pixel `(x, y)` through the inverse View-Projection matrix into a world-space ray, then tests ray intersections against planes, spheres, axis-aligned bounding boxes (slabs), and triangle meshes (Moller-Trumbore) to return the nearest hit with object ID, distance `t`, world position, surface normal, and barycentric coordinates `(u, v)`.

## When to use / when not

**Use it when:**
- Implementing tap-to-select, unit picking, gizmo dragging, line-of-sight checks, or hitscan weapon traces in a 3D Swift/Metal engine.
- You need exact world-space contact points, face normals, or triangle barycentric coordinates for UV lookup and decal placement without pulling in a full physics engine.
- Scene counts are small to moderate (tens to a few hundred primitives), or as the narrow-phase kernel behind a BVH / octree broad phase.

**Do not use it when:**
- You are picking against tens of thousands of triangles every frame without a spatial acceleration structure (add a BVH first, or use a GPU object-ID render target).
- You need continuous swept-volume queries (capsule/sphere casts) rather than infinitely thin rays.
- Your objects rely on vertex-shader displacement or GPU skinning that does not exist on the CPU; GPU ID-buffer picking handles displaced silhouettes more accurately.

## How it works

### 1. Screen pixel to world ray (Metal NDC)

Given a top-left pixel `(x, y)` in a viewport `(W, H)`:
1. Map to Normalized Device Coordinates: `ndcX = 2 * x / W - 1`, `ndcY = 1 - 2 * y / H`.
2. Unproject both the near plane point `(ndcX, ndcY, 0, 1)` and far plane point `(ndcX, ndcY, 1, 1)` by multiplying with `inverse(P * V)` and dividing by `w`.
3. Set `ray.origin = nearWorld` and `ray.direction = normalize(farWorld - nearWorld)`. Starting on the near plane means any valid hit with `t >= 0` is automatically in front of `nearZ`.

In our test suite at `1280x720` (`fovY = 60 deg`, `nearZ = 0.1`, `farZ = 100.0`), the center pixel matches camera forward with `0.00e+00` error, corner rays match the exact FOV tangents within `2.75e-07`, and projecting then unprojecting world points down to `z = -40 m` round-trips with a maximum error of `7.44e-04 m`.

### 2. Analytic primitive intersections

- **Plane**: `t = dot(p0 - o, n) / dot(d, n)`, rejecting `|dot(d, n)| < 1e-6` to guard against parallel rays.
- **Sphere**: solves `t^2 + 2 b t + c = 0` with `b = dot(o - center, d)` and `c = |o - center|^2 - r^2`. If the ray starts inside the sphere (`t0 < tMin` and `t1 >= tMin`), it returns the exit hit `t1` and flips the normal inward so `dot(n, d) < 0`.
- **AABB (Kay-Kajiya slab method)**: intersects the ray against the three axis slabs `[min_i, max_i]`. For any axis with `|d_i| < 1e-8`, it tests `min_i <= o_i <= max_i` directly instead of dividing by zero, avoiding NaNs on exact axial rays.
- **Triangle (Moller-Trumbore)**: computes `edge1 = v1 - v0`, `edge2 = v2 - v0`, determinant `det = dot(edge1, cross(d, edge2))`, and solves directly for `(t, u, v)` with `u >= 0`, `v >= 0`, `u + v <= 1`. Backface culling is a single branch (`det < eps` vs `abs(det) < eps`).

### 3. Scene picking and tuning numbers

`ScenePicker.pick` narrows `closestT` after every hit so distant primitives fail fast during the same traversal.

| Parameter / Metric | Value | Kind | Notes |
| --- | --- | --- | --- |
| `tMin` self-intersection bias | `1e-4 m` | GUESS | Prevents re-hitting the origin surface on shadow/secondary rays |
| Parallel axis epsilon (`slab` / `tri`) | `1e-8` / `1e-7` | GUESS | Guards against `1 / dir` NaNs on axial or coplanar rays |
| Demo scene camera `fovY` / `nearZ` / `farZ` | `50 deg` / `0.25 m` / `30 m` | GUESS | Starting viewport setup for `media/picking.png` |
| Metal `[0, 1]` unproject round-trip max err | `7.44e-04 m` | MEASURED | Across near (`z = 7.2`), mid (`z = 0`), and far (`z = -40`) points |
| Moller-Trumbore barycentric recon err | `7.45e-08 m` | MEASURED | Reconstructed `(1-u-v)*v0 + u*v1 + v*v2` vs ray point |
| Picked pyramid pixel `(238, 118)` | `t = 5.40 m`, `(u, v) = (0.08, 0.57)` | MEASURED | Demo scene raycast output (`ID 4`, triangle mesh) |
| Throughput (200k rays, 4 objects / 4 tris) | `273.3 ns/ray` (`3.66 M rays/s`) | MEASURED | Single-threaded Swift `-O`, Apple Silicon laptop class |

## Code walk-through

The core of the pipeline is Metal NDC unprojection paired with the Moller-Trumbore triangle kernel in `RaycastPicking.swift`:

```swift
public func screenRay(pixel: SIMD2<Float>, viewport: SIMD2<Float>) -> Ray3D {
    let ndcX = (2.0 * pixel.x / viewport.x) - 1.0
    let ndcY = 1.0 - (2.0 * pixel.y / viewport.y)
    let invVP = simd_inverse(viewProjectionMatrix())

    let nearH = invVP * SIMD4<Float>(ndcX, ndcY, 0.0, 1.0)
    let farH = invVP * SIMD4<Float>(ndcX, ndcY, 1.0, 1.0)
    let nearWorld = SIMD3<Float>(nearH.x, nearH.y, nearH.z) / nearH.w
    let farWorld = SIMD3<Float>(farH.x, farH.y, farH.z) / farH.w

    return Ray3D(origin: nearWorld, direction: farWorld - nearWorld)
}

public func intersectRayTriangle(
    ray: Ray3D, triangle: Triangle3D, cullBackface: Bool = false,
    tMin: Float = 1e-4, tMax: Float = .greatestFiniteMagnitude, objectID: Int = 0
) -> RayHit? {
    let eps: Float = 1e-7
    let edge1 = triangle.v1 - triangle.v0
    let edge2 = triangle.v2 - triangle.v0
    let pvec = simd_cross(ray.direction, edge2)
    let det = simd_dot(edge1, pvec)
    if cullBackface ? (det < eps) : (abs(det) < eps) { return nil }

    let invDet = 1.0 / det
    let tvec = ray.origin - triangle.v0
    let u = simd_dot(tvec, pvec) * invDet
    if u < 0.0 || u > 1.0 { return nil }

    let qvec = simd_cross(tvec, edge1)
    let v = simd_dot(ray.direction, qvec) * invDet
    if v < 0.0 || (u + v) > 1.0 { return nil }

    let t = simd_dot(edge2, qvec) * invDet
    if t < tMin || t > tMax { return nil }
    var n = simd_normalize(simd_cross(edge1, edge2))
    if simd_dot(n, ray.direction) > 0 { n = -n }
    return RayHit(objectID: objectID, distance: t, point: ray.point(at: t),
                  normal: n, barycentric: SIMD2<Float>(u, v), primitiveKind: "triangle")
}
```

Notice two practical details:
1. Unprojecting `ndcZ = 0.0` (not `-1.0` as in OpenGL) matches Metal's `[0, 1]` clip depth range.
2. In `intersectRayTriangle`, each rejection (`det`, `u`, `v`, `t`) exits before doing the next cross product, keeping misses fast.

## Pitfalls

- **Using OpenGL NDC depth `[-1, 1]` with a Metal projection matrix:** Unprojecting `ndcZ = -1` instead of `0` places the ray origin behind the camera and flips or skews picking directions. Always match `ndcZ = 0` to `nearZ` and `ndcZ = 1` to `farZ` (or swapped if using reversed-Z).
- **Forgetting top-left vs bottom-left Y flip:** UIKit/AppKit touch coordinates and Metal texture origins put `y = 0` at the top, while clip space has `ndcY = +1` at the top. Omitting `1.0 - 2.0 * y / height` vertically mirrors every tap pick.
- **Dividing by zero in AABB slab tests:** Computing `1.0 / ray.direction[axis]` when a ray travels exactly along an axis (for example `(0, 0, -1)`) yields `0 * inf = NaN` if the origin sits right on a box face. Branch on `abs(dir) < 1e-8` first.
- **Unnormalized ray direction breaking distance `t`:** Ray-sphere and slab formulas assume `|direction| == 1` if you compare `t` in world meters across objects. Normalize once in `Ray3D.init` so `distance` is always true Euclidean length.
- **Ignoring Retina backing scale:** On iOS/macOS, `CGPoint` tap coordinates are in logical points while your drawable size may be in physical pixels (`2x` or `3x`). Pass both `pixel` and `viewport` in the same coordinate unit.

## How we test it

Compile and run the standalone Swift test suite:

```bash
swiftc -O -swift-version 5 RaycastPicking.swift main.swift -o /tmp/t_raycast && /tmp/t_raycast && rm -f /tmp/t_raycast
```

To regenerate the visual diagram from the compiled Swift `--dump` output:

```bash
python3 -B render.py
```

The test harness runs 13 distinct `check(...)` assertions verifying: center-pixel alignment with camera forward, corner-ray FOV tangents, Metal `[0, 1]` project-unproject round-trip accuracy, ray-plane parallel/behind rejection, ray-sphere front/miss/inside-origin handling, all 6 AABB face normals, zero-direction parallel slab safety, Moller-Trumbore barycentric bounds and vertex reconstruction, backface culling toggle, nearest-hit ordering across overlapping primitives, `tMin`/`tMax` clipping, 200k-ray throughput, and bit-identical determinism across seeded runs.

## Try this

1. **Switch to Reversed-Z (`nearZ -> 1`, `farZ -> 0`):** Flip the projection `z` mapping in `projectionMatrixMetal()` and swap `0.0` / `1.0` in `screenRay()`, then re-run check #3 with a distant point at `z = -5000 m` and measure how much the unproject round-trip error shrinks.
2. **Add an AABB broad phase around the pyramid mesh:** Wrap `pyramidTris` in a bounding `AABB3D` and skip the per-triangle loop when `intersectRayAABB` misses; compare the 200k-ray benchmark `ns/ray` before and after.
3. **Move the picked pixel in `main.swift`:** Change `pickPixel` in `dumpVisualData()` to land on the sphere (`(82, 130)`) or box (`(154, 125)`), re-run `python3 -B render.py`, and inspect how the crosshair, hit distance `t`, and top-down frustum ray update in `media/picking.png`.
