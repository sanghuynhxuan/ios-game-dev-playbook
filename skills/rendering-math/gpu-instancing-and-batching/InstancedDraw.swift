import Foundation
import Metal
import simd

/// Compile-checked together with the rest of this folder (the file only type checks Metal API use,
/// main.swift exercises it only if a GPU device is available).

/// A ring of instance buffers, one slot per frame in flight (triple buffering), so the CPU never
/// overwrites data the GPU is still reading.
final class InstanceRing {
    let buffer: MTLBuffer
    let slotSize: Int
    let slots: Int
    private(set) var current = 0

    init?(device: MTLDevice, maxInstances: Int, slots: Int = 3) {
        slotSize = maxInstances * MemoryLayout<InstanceData>.stride
        self.slots = slots
        guard let b = device.makeBuffer(length: slotSize * slots, options: .storageModeShared) else { return nil }
        buffer = b
    }

    /// Call once per frame (after waiting on the frame semaphore). Returns the byte offset to bind.
    func upload(_ instances: [InstanceData]) -> Int {
        current = (current + 1) % slots
        let offset = current * slotSize
        write(instances, to: buffer.contents(), byteOffset: offset)
        return offset
    }
}

struct MeshBuffers {
    var vertexBuffer: MTLBuffer
    var indexBuffer: MTLBuffer
    var indexCount: Int
}

/// One draw call, `count` copies. In the vertex function read `instances[instance_id]`.
func drawInstanced(encoder: MTLRenderCommandEncoder, mesh: MeshBuffers, ring: InstanceRing, instanceByteOffset: Int, count: Int) {
    encoder.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
    encoder.setVertexBuffer(ring.buffer, offset: instanceByteOffset, index: 1)
    encoder.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indexCount, indexType: .uint16,
                                  indexBuffer: mesh.indexBuffer, indexBufferOffset: 0, instanceCount: count)
}
