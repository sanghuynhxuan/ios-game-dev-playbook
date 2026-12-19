import Foundation
import simd

typealias Mat4 = simd_float4x4
let identity4 = matrix_identity_float4x4

func translation(_ t: SIMD3<Float>) -> Mat4 {
    var m = identity4
    m.columns.3 = SIMD4(t.x, t.y, t.z, 1)
    return m
}
func scaling(_ s: SIMD3<Float>) -> Mat4 {
    Mat4(diagonal: SIMD4(s.x, s.y, s.z, 1))
}
func rotation(_ q: simd_quatf) -> Mat4 { Mat4(q) }

/// Local pose of a node relative to its parent. matrix = T * R * S: scale first, then rotate, then move.
struct LocalTransform {
    var position = SIMD3<Float>(0, 0, 0)
    var rotation = simd_quatf(angle: 0, axis: [0, 0, 1])
    var scale = SIMD3<Float>(1, 1, 1)
    var matrix: Mat4 { translation(position) * Mat4(rotation) * scaling(scale) }
}

/// Scene node with a cached world matrix and a dirty flag.
/// Invariant: if a node is dirty, every descendant is dirty too (so markDirty can stop early).
final class Node {
    let name: String
    private(set) weak var parent: Node?
    private(set) var children: [Node] = []
    var local = LocalTransform() { didSet { markDirty() } }

    private var cachedWorld = identity4
    private var dirty = true
    nonisolated(unsafe) static var recomputeCount = 0   // test counter: how many matrix products we did

    init(_ name: String, position: SIMD3<Float> = [0, 0, 0]) {
        self.name = name
        local.position = position
    }

    var world: Mat4 {
        if dirty {
            cachedWorld = (parent?.world ?? identity4) * local.matrix
            dirty = false
            Node.recomputeCount += 1
        }
        return cachedWorld
    }
    var worldPosition: SIMD3<Float> { let c = world.columns.3; return SIMD3(c.x, c.y, c.z) }

    private func markDirty() {
        if dirty { return }
        dirty = true
        for c in children { c.markDirty() }
    }

    func add(_ child: Node) {
        child.parent?.children.removeAll { $0 === child }
        child.parent = self
        children.append(child)
        child.markDirty()
    }

    /// Reparent. With keepWorld the child stays where it is on screen: local = inverse(parentWorld) * oldWorld.
    /// The result is decomposed back into T, R, S; this only works if the combined matrix has no shear.
    func reparent(_ child: Node, keepWorld: Bool) {
        let old = child.world
        add(child)
        guard keepWorld else { return }
        let m = world.inverse * old
        let px = SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let py = SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let pz = SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        let s = SIMD3<Float>(simd_length(px), simd_length(py), simd_length(pz))
        let r = simd_float3x3(px / s.x, py / s.y, pz / s.z)
        child.local = LocalTransform(position: SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z),
                                     rotation: simd_quatf(r), scale: s)
    }
}
