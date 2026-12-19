import Foundation
import Metal
import simd

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}

// 1. layout: the Swift struct must match the Metal one byte for byte
check(MemoryLayout<InstanceData>.size == 80 && MemoryLayout<InstanceData>.stride == 80 && MemoryLayout<InstanceData>.alignment == 16,
      "InstanceData: size 80, stride 80, alignment 16")
check(MemoryLayout<InstanceData>.offset(of: \.color) == 64, "color starts at byte 64, right after the 64 byte matrix")
check(MemoryLayout<PackedInstance>.stride == 48 || MemoryLayout<PackedInstance>.stride == 32, "PackedInstance stride is \(MemoryLayout<PackedInstance>.stride)")
print("INFO  SIMD3<Float> size \(MemoryLayout<SIMD3<Float>>.size), stride \(MemoryLayout<SIMD3<Float>>.stride), alignment \(MemoryLayout<SIMD3<Float>>.alignment) (matches MSL float3, not packed_float3)")
check(MemoryLayout<SIMD3<Float>>.stride == 16, "SIMD3<Float> occupies 16 bytes like Metal float3 (use packed_float3 for 12)")

// 2. byte round trip through raw memory at an offset
let ident = matrix_identity_float4x4
let src = (0..<5).map { InstanceData(model: ident, color: SIMD4(Float($0), 0, 0, 1)) }
let raw = UnsafeMutableRawPointer.allocate(byteCount: 80 * 12, alignment: 16)
defer { raw.deallocate() }
write(src, to: raw, byteOffset: 80 * 3)
let back = read(count: 5, from: raw, byteOffset: 80 * 3)
check(zip(src, back).allSatisfy { $0.color == $1.color }, "write then read at byte offset 240 returns the same data")
check(raw.load(fromByteOffset: 80 * 3 + 64, as: Float.self) == 0 && raw.load(fromByteOffset: 80 * 4 + 64, as: Float.self) == 1, "instance i sits at i * stride")

// 3. draw call counting for a forest: 3 tree meshes x 2 materials, 1000 objects
var items: [DrawItem] = []
for i in 0..<1000 { items.append(DrawItem(mesh: i % 3, material: (i / 3) % 2)) }
check(drawCalls(items: items, instanced: false) == 1000, "naive: 1000 objects = 1000 draw calls")
check(drawCalls(items: items, instanced: true) == 6, "instanced: 6 groups = 6 draw calls")
check(drawCalls(items: items, instanced: true, maxInstancesPerCall: 100) == 12, "instanced with a cap of 100 per call: 12 calls (ceil of each group)")

// 4. sorting by material cuts state changes
let sortedItems = items.sorted { ($0.material, $0.mesh) < ($1.material, $1.mesh) }
let sw0 = materialSwitches(items), sw1 = materialSwitches(sortedItems)
check(sw0 > 300 && sw1 == 1, "material switches: \(sw0) unsorted, \(sw1) sorted")

// 5. CPU cost model (the per call and per instance microseconds are guesses)
let naiveMs = cpuMs(calls: 1000, instances: 1000), instMs = cpuMs(calls: 6, instances: 1000)
check(abs(naiveMs - 15.05) < 0.01 && instMs < 0.2, "model: naive \(naiveMs) ms vs instanced \(instMs) ms of CPU per frame")
check(naiveMs / instMs > 50, "instancing is \(Int(naiveMs / instMs))x cheaper on the CPU in this model")

// 6. bandwidth
let bytes80 = instanceBytes(count: 10_000, stride: 80), bytes48 = instanceBytes(count: 10_000, stride: MemoryLayout<PackedInstance>.stride)
check(bytes80 == 800_000 && bytes80 * 60 == 48_000_000, "10,000 instances x 80 bytes = 0.8 MB per frame, 48 MB/s at 60 fps")
check(bytes48 < bytes80, "the packed layout (\(MemoryLayout<PackedInstance>.stride) bytes) uploads less")

// 7. real device ring buffer, if a GPU is present (the sandbox may have none)
if let device = MTLCreateSystemDefaultDevice(), let ring = InstanceRing(device: device, maxInstances: 1000) {
    let o1 = ring.upload(src), o2 = ring.upload(src), o3 = ring.upload(src), o4 = ring.upload(src)
    check(Set([o1, o2, o3]).count == 3 && o4 == o1, "ring buffer: 3 distinct slots, the 4th reuses the 1st (offsets \(o1), \(o2), \(o3))")
    let got = read(count: 5, from: ring.buffer.contents(), byteOffset: o2)
    check(got[4].color.x == 4, "data uploaded through MTLBuffer reads back")
} else {
    print("SKIP  no Metal device available, ring buffer test not run")
}

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
