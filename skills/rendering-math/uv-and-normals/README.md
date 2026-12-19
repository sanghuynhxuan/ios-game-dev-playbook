# UVs, tangent space and normal maps

![lit sphere with and without normal map, and with green flipped](media/sphere-normal-map.png)

*CPU ray-cast, same light for all three. Left: smooth sphere. Second: bumps lit from upper left. Third: the same map with the green channel flipped, so the bumps look like dents. Right: the map itself (the cells are stretched because the image is square). Render: [render.py](render.py).*

## What it is

* **UVs** map a 3D surface onto a 2D texture: each vertex stores `(u, v)`.
* **Tangent space** is a small coordinate frame at every surface point: `T` points along increasing `u`, `B` (bitangent) along increasing `v`, `N` is the surface normal. A normal map stores a normal in *that* frame, so the same map works on any mesh, in any pose, and when the mesh animates.
* **Decoding**: a texel `(r,g,b)` in 0..255 becomes `n = 2*(r,g,b)/255 - 1`. Flat is `(128,128,255)`, which is why normal maps look blue-purple.

## When to use / when not

Use normal maps for surface detail that is too small for triangles (rivets, cloth weave, scratches, brick). Do not use them for silhouettes (they cannot change the outline), for very low-poly big shapes (the lighting detail fights the flat faces at a grazing angle), or in a flat unlit art style where nothing reads normals. For 2D sprites with a light, a normal map is the right tool, and the tangent frame is trivially `T=x`, `B=y`, `N=z`.

## How it works

**Tangent from UVs.** For a triangle with edges `e1 = p1-p0`, `e2 = p2-p0` and UV deltas `(du1,dv1)`, `(du2,dv2)`: solve `e = du*T + dv*B`. With `r = 1/(du1*dv2 - du2*dv1)`:
`T = (e1*dv2 - e2*dv1) * r`, `B = (e2*du1 - e1*du2) * r`.
Test 1: a unit quad with `uv = (0,0),(1,0),(0,1)` gives `T=(1,0,0)`, `B=(0,1,0)`. Test 2: tile the UVs 2x and `|T|` becomes 0.5 (so normalize after averaging over the triangles that share a vertex). Test 3: flip `v` (image origin at the top) and `B` points to `-Y`; the sign must be stored as handedness `w = +1 or -1`, then `B = cross(N, T) * w` in the shader.

**Orthonormalize.** Interpolated `N` and `T` are not perpendicular. `T' = normalize(T - N*dot(N,T))` (Gram-Schmidt), then `B = cross(N, T') * w` (test 5).

**Normal from a height field.** If the height rises by `dh/ds` per unit along `T`: `n = normalize(-dh/ds, -dh/dt, 1)`. A ramp `h = 0.1 s` gives `(-0.1, 0, 1)` normalized: the normal tilts away from the uphill side (test 8).

**The green channel.** There are two conventions for "up" in a normal map. OpenGL style: `+Y` (green) points toward increasing `v` going up the image. DirectX style: green points down. Tools differ (glTF, Blender and Unity use the OpenGL style; Unreal uses the DirectX style; verify in your own tool chain, this is from memory). Load a DirectX map into an OpenGL shader and every bump that should face the light faces away from it. Test 7 with numbers: light from above `(0,1,1)`, surface facing `+Z`, a bump tilted up: correct = 0.949, flat = 0.707, flipped = 0.316. In the render the studs become dimples.

| Choice | Recommendation | Why |
|---|---|---|
| Texture format | linear, not sRGB (`rgba8Unorm`, or BC5/ASTC two-channel + reconstruct z) | sRGB decoding bends the vectors |
| Reconstruct z | `z = sqrt(1 - x*x - y*y)` for 2-channel formats | saves memory (guess: half the size of RGBA8 with BC5) |
| Mip filtering | normalize in the shader after sampling | averaged normals get shorter (flattens the look) |
| Tangent generation | MikkTSpace (the baker's choice), not your own | tangents must match what the map was baked with |

## Code walk-through

The frame and the decode ([Normals.swift](Normals.swift)):

```swift
struct TBN {
    var t: V3, b: V3, n: V3
    init(normal: V3, tangent: V3, bitangent: V3) {
        n = simd_normalize(normal)
        t = simd_normalize(tangent - n * simd_dot(n, tangent))          // Gram-Schmidt
        let w: Float = simd_dot(simd_cross(n, t), bitangent) < 0 ? -1 : 1
        b = simd_cross(n, t) * w
    }
    func toWorld(_ v: V3) -> V3 { t * v.x + b * v.y + n * v.z }
}

func decodeNormal(r: UInt8, g: UInt8, b: UInt8, flipGreen: Bool = false) -> V3 {
    var n = V3(Float(r), Float(g), Float(b)) / 255 * 2 - 1
    if flipGreen { n.y = -n.y }
    return simd_normalize(n)
}
```

[normalmap.metal](normalmap.metal) does the same in a fragment shader (**not compile-checked**: the Metal toolchain was not installed on the machine where this was written). The sphere mapping uses `u = 0.5 - atan2(z, x) / 2pi` so that `u` grows to the right when seen from outside; the `0.5 +` version mirrors your textures (test 9 checks `cross(T, B) = N` and that moving along `T` raises `u`).

## Pitfalls

1. **Flipped green** (above). Symptom: bumps look inverted, only when light moves vertically. Easy to miss with a light from the side.
2. **sRGB flag on the normal map.** Gamma-decoded values give a washed, too-flat look. Use a linear pixel format.
3. **Mirrored UVs without handedness.** The left half of a symmetric character looks inside out. Store `w` and use `B = cross(N,T) * w`.
4. **Not re-normalizing after interpolation or mip filtering.** Length shrinks, specular dies. Normalize `N`, `T` and the sampled normal.
5. **Baking in one tangent basis, rendering in another.** Tiny seams and shading breaks at UV islands. Bake and render with the same MikkTSpace implementation.
6. **Non-uniform scale on the mesh.** Transform normals with the inverse transpose, and keep the tangent `T` transformed by the plain model matrix.
7. **Using a normal map on a pole of a UV sphere.** The tangent is undefined at the poles (`cos(theta) = 0`), a singularity; the render clamps it.

## How we test it

```sh
swiftc -O Normals.swift main.swift -o un && ./un
```

15 checks: tangent/bitangent from UVs (aligned, tiled, mirrored), decode and encode round trip (8-bit error under 0.01), flipGreen, orthonormal frames from sloppy inputs, flat texel equals vertex normal, the lit/flat/flipped ordering, ramp slope, sphere frame handedness and `u` direction at five points, pole values of `v`, and that the tangent-space normal rotates with the object. Expected last line: `all checks PASS`. Render: `python3 -B render.py`.

## Try this

1. Swap the bump function in `render.py` for a brick pattern (rectangular height with a groove) and see which edges the green flip makes wrong.
2. Add a second light from below and render both flipped and correct; with two lights the error is harder to see, which is why it survives in shipped games.
3. In Swift, generate an actual 64x64 `UInt8` normal map from a height field with central differences, encode it, decode it, and measure the largest angular error against the analytic normal.

Related: [materials and light cookbook](../../../docs/11-cookbook-materials-and-light.md), [shadow-mapping-bias](../shadow-mapping-bias/README.md).
