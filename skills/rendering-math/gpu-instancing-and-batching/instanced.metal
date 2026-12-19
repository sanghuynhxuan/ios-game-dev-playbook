// NOT COMPILE-CHECKED (the Metal toolchain was not installed where this was written).
// Vertex function for the instanced draw in InstancedDraw.swift.
#include <metal_stdlib>
using namespace metal;

struct Vertex { float3 position [[attribute(0)]]; float3 normal [[attribute(1)]]; };
struct InstanceData { float4x4 model; float4 color; };       // 80 bytes, must match the Swift struct
struct Uniforms { float4x4 viewProjection; };

struct VOut { float4 position [[position]]; float4 color; float3 normal; };

vertex VOut instancedVertex(Vertex v [[stage_in]],
                            constant Uniforms &u [[buffer(2)]],
                            const device InstanceData *instances [[buffer(1)]],
                            uint iid [[instance_id]])
{
    InstanceData inst = instances[iid];
    VOut o;
    float4 world = inst.model * float4(v.position, 1.0);
    o.position = u.viewProjection * world;
    o.normal = (inst.model * float4(v.normal, 0.0)).xyz;     // uniform scale only, else use the inverse transpose
    o.color = inst.color;
    return o;
}
