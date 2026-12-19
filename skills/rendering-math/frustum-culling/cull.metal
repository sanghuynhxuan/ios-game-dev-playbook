// NOT COMPILE-CHECKED (the Metal toolchain was not installed where this was written).
// GPU frustum culling: one thread per instance, writes visible indices with an atomic counter.
#include <metal_stdlib>
using namespace metal;

struct CullUniforms {
    float4 planes[6];     // xyz = unit normal, w = d, positive side is inside
    uint   instanceCount;
};
struct InstanceBounds { float3 center; float radius; };

kernel void cullInstances(constant CullUniforms &u            [[buffer(0)]],
                          const device InstanceBounds *bounds [[buffer(1)]],
                          device uint *visibleIndices         [[buffer(2)]],
                          device atomic_uint *visibleCount    [[buffer(3)]],
                          uint id [[thread_position_in_grid]])
{
    if (id >= u.instanceCount) return;
    InstanceBounds b = bounds[id];
    for (int i = 0; i < 6; ++i) {
        if (dot(u.planes[i].xyz, b.center) + u.planes[i].w < -b.radius) return;   // outside one plane
    }
    uint slot = atomic_fetch_add_explicit(visibleCount, 1, memory_order_relaxed);
    visibleIndices[slot] = id;      // later: drawIndexedPrimitives with an indirect buffer, or read back the count
}
