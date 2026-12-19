# Transform hierarchy

![composition order](media/composition-order.png)

*Left and middle: the same two matrices in opposite order give different places (red = local X axis, green = local Y axis). Right: a three-node chain. CPU render: [render.py](render.py).*

## What it is

A scene graph where every node stores a **local** transform (position, rotation, scale relative to its parent) and the engine derives a **world** matrix: `world = parent.world * local`. Move a car and the wheels, driver and flag move with it, with no extra code. This folder has a small `Node` class ([Transform.swift](Transform.swift)) with cached world matrices, a dirty flag and a keep-world reparent.

## When to use / when not

Use for: characters with attachments (weapon in hand), turrets on tanks, UI trees, camera rigs (pivot, boom, camera), anything with "this follows that".

Skip for: thousands of independent particles or instances (store world matrices directly in a flat array; a tree walk per particle is wasted work), and for physics bodies (the physics engine owns world transforms; parent them only for visuals).

## How it works

**Matrices act on column vectors, so the rightmost matrix is applied first.**
`T * R` rotates about the object's own origin, then moves it. `R * T` moves it, then swings it around the world origin (middle panel). Most "my object orbits instead of spinning" bugs are this.

**Local matrix = T * R * S.** Scale first (in object space), rotate, then translate. Worked example from test 2: position (1,0,0), rotate 90 degrees about Z, scale 2, point (1,0,0): scale gives (2,0,0), rotation gives (0,2,0), translate gives (1,2,0).

**World matrix** = product of locals from the root down: `world(leaf) = L(root) * L(child) * L(leaf)`. Example (test 3): parent at (10,0,0) rotated 90 degrees, child at local (1,0,0): the child's world position is (10,1,0), because the parent's rotation turns the child's offset.

**Dirty flag.** Recomputing every node every frame costs one 4x4 multiply per node (64 multiply-adds). Cache it and only recompute after a change. Invariant used here: *a dirty node implies all its descendants are dirty*, so `markDirty` can stop when it meets an already dirty node. Test 7: moving the root of a 3-node chain recomputes 3 matrices once, moving the leaf recomputes 1, asking again recomputes 0.

**Reparent keeping world position:** `newLocal = inverse(newParent.world) * oldWorld`. Without the inverse the object jumps (test 9).

| Decision | Recommendation | Why |
|---|---|---|
| Store local as TRS or as a matrix | TRS (position, quaternion, scale) | easy to animate and blend; matrix only as a cache |
| Uniform vs non-uniform scale on parents | uniform | non-uniform parent scale plus a rotated child gives **shear** (test 10) that TRS cannot represent |
| Depth of tree (guess) | under about 8 levels for gameplay objects | cost is linear, but deep chains are usually a design smell |
| Normal matrix | `transpose(inverse(upper3x3(world)))` when scale is non-uniform | plain world matrix skews normals |

## Code walk-through

The world getter with caching, and the dirty propagation ([Transform.swift](Transform.swift)):

```swift
var world: Mat4 {
    if dirty {
        cachedWorld = (parent?.world ?? identity4) * local.matrix
        dirty = false
        Node.recomputeCount += 1
    }
    return cachedWorld
}

private func markDirty() {
    if dirty { return }          // invariant: dirty node => dirty subtree
    dirty = true
    for c in children { c.markDirty() }
}
```

Reparent keeping the world pose (decompose back into T, R, S):

```swift
let old = child.world
add(child)
let m = world.inverse * old
let s = SIMD3<Float>(simd_length(px), simd_length(py), simd_length(pz))  // column lengths = scale
let r = simd_float3x3(px / s.x, py / s.y, pz / s.z)
child.local = LocalTransform(position: SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z),
                             rotation: simd_quatf(r), scale: s)
```

## Pitfalls

1. **Wrong multiplication order** (see above). Write `parent * local`, never `local * parent`.
2. **Reading `world` of a node in the middle of editing its parent.** With a dirty flag this is safe, with manual caches you get a one frame lag. Always go through the getter.
3. **Non-uniform scale on a parent.** Shear appears when a child is rotated. Either keep parent scale uniform or put the squash on a leaf mesh node that has no children.
4. **Reparenting without compensating.** The object teleports. Use the keep-world path, and check the matrix has no shear before decomposing.
5. **Strong reference cycles.** `parent` must be `weak` (as here) or nodes never free.
6. **Mirroring (negative scale).** Flips triangle winding; flip the culling mode for that draw, or the mesh looks inside out.
7. **Float drift in deep chains.** Rebuild from TRS each time (as here) instead of multiplying deltas into the world matrix frame after frame.

## How we test it

```sh
swiftc -O Transform.swift main.swift -o th && ./th
```

13 checks: both multiplication orders with exact numbers, TRS order, parent rotation and scale effects, three-level product equals the manual product, inverse, the three recompute counts, reparent with and without keep-world, and shear detection. Expected last line: `all checks PASS`. Render: `python3 -B render.py`.

## Try this

1. Add `lookAt(target)` that sets `local.rotation` so the node's local Z faces a world point; test that `world * (0,0,1,0)` points at the target.
2. Replace the recursive `markDirty` with a global frame counter (a node is stale if `parent.version > myVersion`) and compare the recompute counts for a tree where only one leaf moves.
3. Give the grandchild a non-uniform scale parent, then decompose its world matrix: measure how far the columns are from perpendicular.

Related: [lighting and normals cookbook](../../../docs/11-cookbook-materials-and-light.md).
