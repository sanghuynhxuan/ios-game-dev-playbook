// NOT COMPILE-CHECKED (the Metal toolchain was not installed where this was written).
// Shadow lookup with hardware PCF and a slope scaled normal offset. The depth pass uses setDepthBias on the encoder.
#include <metal_stdlib>
using namespace metal;

// CPU side, shadow depth pass (Swift):
//   encoder.setDepthBias(1.0, slopeScale: 2.0, clamp: 0.0)      // constant units, slope scale: start here (guess), tune per map size
//   encoder.setCullMode(.front)                                  // optional: render back faces to hide acne, closed meshes only

struct ShadowUniforms {
    float4x4 lightViewProj;
    float    texelWorldSize;   // world size of one shadow texel at the receiver
    float    normalOffsetScale; // about 1.0 to 2.0 texels (guess)
};

float shadowFactor(float3 worldPos, float3 N, float3 L,
                   constant ShadowUniforms &u,
                   depth2d<float> shadowMap)
{
    // push the receiver along its normal, more when the surface is steep to the light
    float cosT = saturate(dot(N, L));
    float sinT = sqrt(1.0 - cosT * cosT);
    float3 p = worldPos + N * (u.normalOffsetScale * u.texelWorldSize * sinT);

    float4 lp = u.lightViewProj * float4(p, 1.0);
    float3 ndc = lp.xyz / lp.w;
    float2 uv = float2(ndc.x * 0.5 + 0.5, 1.0 - (ndc.y * 0.5 + 0.5));   // Metal texture origin is top left
    if (any(uv < 0.0) || any(uv > 1.0) || ndc.z > 1.0) return 1.0;       // outside the map: lit

    constexpr sampler cmp(coord::normalized, filter::linear, address::clamp_to_edge, compare_func::less_equal);
    return shadowMap.sample_compare(cmp, uv, ndc.z);                     // 2x2 hardware PCF, 0 = shadowed, 1 = lit
}
