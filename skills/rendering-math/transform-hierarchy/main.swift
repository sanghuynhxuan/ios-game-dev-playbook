import Foundation
import simd

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}
func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ e: Float = 1e-4) -> Bool { simd_length(a - b) <= e }
func apply(_ m: Mat4, _ p: SIMD3<Float>) -> SIMD3<Float> { let r = m * SIMD4(p.x, p.y, p.z, 1); return SIMD3(r.x, r.y, r.z) }
func matNear(_ a: Mat4, _ b: Mat4, _ e: Float = 1e-4) -> Bool {
    (0..<4).allSatisfy { simd_length(a[$0] - b[$0]) <= e }
}
let z90 = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
let p: SIMD3<Float> = [1, 0, 0]

// 1. order: T * R rotates first then moves; R * T moves first then rotates
let T = translation([2, 0, 0]), R = rotation(z90)
check(near(apply(T * R, p), [2, 1, 0]), "T * R : rotate about own origin, then translate")
check(near(apply(R * T, p), [0, 3, 0]), "R * T : translate, then orbit the world origin")

// 2. local TRS = scale first
var lt = LocalTransform(); lt.position = [1, 0, 0]; lt.rotation = z90; lt.scale = [2, 2, 2]
check(near(apply(lt.matrix, p), [1, 2, 0]), "local matrix is T * R * S (scale applied first)")

// 3. child of a rotated, moved parent
let parent = Node("parent", position: [10, 0, 0]); parent.local.rotation = z90
let child = Node("child", position: [1, 0, 0]); parent.add(child)
check(near(child.worldPosition, [10, 1, 0]), "child local (1,0,0) under parent rotated 90: world (10,1,0)")

// 4. parent scale multiplies child offset
parent.local.scale = [2, 2, 2]
check(near(child.worldPosition, [10, 2, 0]), "parent scale 2 doubles the child offset")
parent.local.scale = [1, 1, 1]

// 5. three-level chain equals the manual product
let leaf = Node("leaf", position: [0, 1, 0]); child.add(leaf); child.local.rotation = z90
let manual = parent.local.matrix * child.local.matrix * leaf.local.matrix
check(matNear(leaf.world, manual), "3-level world = parent * child * leaf (root first, left to right)")

// 6. world * inverse = identity
check(matNear(leaf.world * leaf.world.inverse, identity4), "world * world^-1 = identity")

// 7. dirty flag: recompute counts
Node.recomputeCount = 0
_ = leaf.world
check(Node.recomputeCount == 0, "clean tree: asking for world recomputes nothing")
parent.local.position = [11, 0, 0]
_ = leaf.world
check(Node.recomputeCount == 3, "move the root: 3 nodes recompute once")
Node.recomputeCount = 0
leaf.local.position = [0, 2, 0]
_ = leaf.world
check(Node.recomputeCount == 1, "move the leaf: only 1 node recomputes")

// 8. reparent keeping world
let other = Node("other", position: [-5, 3, 0]); other.local.rotation = simd_quatf(angle: 0.7, axis: [0, 1, 0])
let before = leaf.world
other.reparent(leaf, keepWorld: true)
check(matNear(leaf.world, before, 1e-3), "reparent keepWorld: world matrix unchanged")

// 9. reparent without keepWorld jumps
let jumper = Node("jumper", position: [1, 1, 1]); parent.add(jumper)
let w0 = jumper.worldPosition
other.reparent(jumper, keepWorld: false)
check(!near(jumper.worldPosition, w0, 0.1), "reparent without keepWorld: object jumps")

// 10. non-uniform parent scale + rotated child gives shear
let sp = Node("sp"); sp.local.scale = [3, 1, 1]
let sc = Node("sc"); sc.local.rotation = simd_quatf(angle: .pi / 4, axis: [0, 0, 1]); sp.add(sc)
let c0 = sc.world.columns.0, c1 = sc.world.columns.1
check(abs(simd_dot(SIMD3(c0.x, c0.y, c0.z), SIMD3(c1.x, c1.y, c1.z))) > 0.5, "non-uniform parent scale + rotated child: axes no longer perpendicular (shear)")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
