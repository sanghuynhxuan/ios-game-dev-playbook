import Foundation
import simd

/// One instance as the GPU reads it. Matches this MSL struct exactly:
///   struct InstanceData { float4x4 model; float4 color; };     // 80 bytes, 16 byte aligned
struct InstanceData {
    var model: simd_float4x4
    var color: SIMD4<Float>
}

/// A packed alternative: position + uniform scale + yaw + color index, 32 bytes. Decompress in the vertex shader.
///   struct PackedInstance { float3 position; float scale; float yaw; uint colorIndex; float2 pad; };
struct PackedInstance {
    var position: SIMD3<Float>
    var scale: Float
    var yaw: Float
    var colorIndex: UInt32
    var padding: SIMD2<Float> = .zero
}

struct DrawItem { var mesh: Int; var material: Int }

/// Group items that can share one draw call: same mesh and same material (pipeline + textures).
func groups(_ items: [DrawItem]) -> [(key: Int, count: Int)] {
    var counts: [Int: Int] = [:]
    for i in items { counts[i.mesh * 1000 + i.material, default: 0] += 1 }
    return counts.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
}

/// Draw calls needed: one per object (naive), or one per group split by a maximum instance count (instanced).
func drawCalls(items: [DrawItem], instanced: Bool, maxInstancesPerCall: Int = 1 << 16) -> Int {
    if !instanced { return items.count }
    return groups(items).reduce(0) { $0 + ($1.count + maxInstancesPerCall - 1) / maxInstancesPerCall }
}

/// Number of times the material changes if the items are drawn in this order (state changes cost CPU and can flush GPU work).
func materialSwitches(_ items: [DrawItem]) -> Int {
    var n = 0
    for (a, b) in zip(items, items.dropFirst()) where a.material != b.material { n += 1 }
    return n
}

/// CPU submission cost model. perCallUs and perInstanceUs are GUESSES, measure on your target device.
func cpuMs(calls: Int, instances: Int, perCallUs: Float = 15, perInstanceUs: Float = 0.05) -> Float {
    (Float(calls) * perCallUs + Float(instances) * perInstanceUs) / 1000
}

/// Bytes written to the instance buffer each frame.
func instanceBytes(count: Int, stride: Int) -> Int { count * stride }

/// Write instances into raw memory (what you do with buffer.contents()).
func write(_ instances: [InstanceData], to base: UnsafeMutableRawPointer, byteOffset: Int = 0) {
    let p = (base + byteOffset).bindMemory(to: InstanceData.self, capacity: instances.count)
    for (i, v) in instances.enumerated() { p[i] = v }
}
func read(count: Int, from base: UnsafeRawPointer, byteOffset: Int = 0) -> [InstanceData] {
    let p = (base + byteOffset).bindMemory(to: InstanceData.self, capacity: count)
    return (0..<count).map { p[$0] }
}
