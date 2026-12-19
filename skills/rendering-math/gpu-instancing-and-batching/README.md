# GPU instancing and batching

![draw calls and CPU cost model](media/drawcalls-model.png)

*Counting model: draw calls and CPU submission time versus object count (per-call costs are guesses). Render: [render.py](render.py).*

## What it is

Each draw call costs CPU time (validate state, encode, submit). **Instancing** draws many copies of one mesh in a single call; per-copy data (matrix, color) lives in an **instance buffer** that the vertex shader indexes with `instance_id`. **Batching** groups objects by mesh and material so they can share a call. A thousand trees become 3 to 6 calls.

## When to use / when not

Use for repeated things: trees, grass, bullets, coins, crowd members, tiles, particles-as-meshes. Not for unique objects, for objects with different meshes or materials (they cannot share a call; use texture atlases, see [texture-atlas-packing](../texture-atlas-packing/README.md), or texture arrays to merge materials), or when the scene has under about 200 calls and you are GPU bound (it will not help).

## How it works

**Layout.** `InstanceData { float4x4 model; float4 color }` is 64 + 16 = 80 bytes, 16 byte aligned; the Swift and Metal structs must match byte for byte (test 1 checks size 80, stride 80, color at offset 64). Metal `float3` takes 16 bytes inside a struct; Swift `SIMD3<Float>` also takes 16 (test prints it). Use `packed_float3` or a `float4` when you want 12 or want to be explicit. A packed 48 byte layout (position, scale, yaw, color index) uploads about 40% less.

**Counting model.** `calls = number of (mesh, material) groups`, each split by a cap on instances per call. Test 3 (1000 trees, 3 meshes x 2 materials): naive 1000 calls, instanced 6, with a cap of 100 per call 12. Sorting by material reduces material switches from 333 to 1 (test 4).

**Cost model (guessed constants).** `cpu = calls * 15 us + instances * 0.05 us`. 1000 objects: 15.05 ms naive versus 0.11 ms instanced, about 130x (test 5). That is why a naive 1000-object scene cannot hold 60 fps on the CPU side, while the instanced one barely registers. Measure your own per-call cost with Instruments.

**Upload.** 10,000 instances x 80 bytes = 0.8 MB per frame, 48 MB/s at 60 fps (test 6): fine, but use a ring of three buffers (one per frame in flight) so the CPU never writes what the GPU reads (`InstanceRing`, test 7 runs it on a real device when available).

| Technique | Draw calls | Notes |
|---|---|---|
| One call per object | N | simplest, scales badly |
| Instancing | groups | needs identical mesh + material |
| Static batching (merge meshes offline) | few | no per-object culling, more memory |
| Indirect command buffers / GPU-driven | few | advanced, culling on GPU (see [frustum-culling](../frustum-culling/README.md)) |
| Argument buffers / texture arrays | merges materials | more setup |

## Code walk-through

Counting and the instanced draw ([Instancing.swift](Instancing.swift), [InstancedDraw.swift](InstancedDraw.swift)):

```swift
func drawCalls(items: [DrawItem], instanced: Bool, maxInstancesPerCall: Int = 1 << 16) -> Int {
    if !instanced { return items.count }
    return groups(items).reduce(0) { $0 + ($1.count + maxInstancesPerCall - 1) / maxInstancesPerCall }
}

func drawInstanced(encoder: MTLRenderCommandEncoder, mesh: MeshBuffers, ring: InstanceRing, instanceByteOffset: Int, count: Int) {
    encoder.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
    encoder.setVertexBuffer(ring.buffer, offset: instanceByteOffset, index: 1)
    encoder.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indexCount, indexType: .uint16,
                                  indexBuffer: mesh.indexBuffer, indexBufferOffset: 0, instanceCount: count)
}
```

The Swift files above compile (they were built with `swiftc`). [instanced.metal](instanced.metal), the vertex function reading `instances[instance_id]`, is **not compile-checked**: the Metal toolchain was missing on the machine where this was written.

## Pitfalls

1. **Struct mismatch** between Swift and MSL (padding, `float3`). Garbled or exploding instances. Assert `MemoryLayout` sizes at startup.
2. **Overwriting the buffer in flight.** Flicker or tearing. Ring buffer plus a frame semaphore.
3. **Instancing plus culling:** you must compact the visible instances yourself each frame, or draw culled ones for nothing.
4. **Non-uniform scale and normals** in the shader: use the inverse transpose, or restrict to uniform scale.
5. **Tiny meshes.** Instancing a 12 triangle mesh is fine, but if each instance covers under a pixel, vertex work dominates; use LOD ([level-of-detail](../level-of-detail/README.md)).
6. **Sorting translucent instances.** One call draws in index order; transparent instances need CPU sorting of the buffer ([transparency-sorting](../transparency-sorting/README.md)).
7. **Big `setVertexBytes` payloads.** It is limited to 4 KB; use a buffer for instance data.

## How we test it

```sh
swiftc -O Instancing.swift InstancedDraw.swift main.swift -o gi && ./gi
```

16 checks (the Metal ring buffer check prints SKIP if no GPU device exists). Expected last line: `all checks PASS`. Render: `python3 -B render.py`.

## Try this

1. Add a second mesh with 3 LODs to the model and count calls with and without grouping by LOD.
2. Change the guessed 15 us per call to 5 us and 40 us and see where naive crosses 16.6 ms.
3. Write the visible-instance compaction (copy only instances that pass a sphere test into the ring slot) and test the count.

Related: [frame-budget](../frame-budget/README.md).
