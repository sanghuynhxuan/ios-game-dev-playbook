// NOT COMPILE-CHECKED (the Metal toolchain was not installed where this was written).
// Fragment shader: decode a tangent space normal map and light it. Vertex tangent.w holds handedness (+1 or -1).
#include <metal_stdlib>
using namespace metal;

struct VOut {
    float4 position [[position]];
    float3 worldNormal;
    float4 worldTangent;   // xyz = tangent, w = handedness
    float2 uv;
    float3 worldPos;
};

constant bool kFlipGreen = false;   // set true for DirectX style maps (green points down)

fragment float4 fragmentLit(VOut in [[stage_in]],
                            texture2d<float> normalMap [[texture(0)]],
                            constant float3 &lightDir [[buffer(0)]])   // direction TO the light, normalized
{
    constexpr sampler s(filter::linear, mip_filter::linear, address::repeat);
    float3 tn = normalMap.sample(s, in.uv).xyz * 2.0 - 1.0;   // load the map as LINEAR (not sRGB) data
    if (kFlipGreen) tn.y = -tn.y;
    tn = normalize(tn);

    float3 N = normalize(in.worldNormal);
    float3 T = normalize(in.worldTangent.xyz - N * dot(N, in.worldTangent.xyz));   // re-orthogonalize after interpolation
    float3 B = cross(N, T) * in.worldTangent.w;
    float3 n = normalize(T * tn.x + B * tn.y + N * tn.z);

    float diffuse = saturate(dot(n, lightDir));
    return float4(float3(diffuse), 1.0);
}
