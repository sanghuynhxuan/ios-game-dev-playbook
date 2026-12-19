// NOT COMPILE-CHECKED (the Metal toolchain was not installed where this was written).

#include <metal_stdlib>
using namespace metal;

struct SSAOUniforms {
    float4x4 projection;
    float4x4 invProjection;
    float2   halfResInvSize;   // 1.0 / halfResDimensions
    float    radius;           // View-space hemisphere radius (e.g. 0.55)
    float    bias;             // Depth self-occlusion bias (e.g. 0.025)
    float    intensity;        // Occlusion strength multiplier
    float    depthSigma;       // Bilateral edge sensitivity
    uint     sampleCount;      // Typically 8 on mobile TBDR (max 16)
    uint     _pad0;
};

struct FullscreenOut {
    float4 position [[position]];
    float2 uv;
};

// Reconstruct view-space position from hardware depth texture (right-handed -Z forward).
inline float3 reconstructViewPos(float2 uv, float hwDepth, float4x4 invProj) {
    float2 ndcXY = float2(uv.x * 2.0 - 1.0, (1.0 - uv.y) * 2.0 - 1.0);
    float4 clip = float4(ndcXY, hwDepth, 1.0);
    float4 view = invProj * clip;
    return view.xyz / max(view.w, 1e-6);
}

// Pass 1: Half-resolution 8-tap hemisphere SSAO with 4x4 tangent rotation and range-check guard.
fragment half ssaoHalfResFragment(
    FullscreenOut in [[stage_in]],
    texture2d<float> depthTex [[texture(0)]],
    texture2d<half>  normalTex [[texture(1)]],
    texture2d<half>  rotTile4x4 [[texture(2)]],
    constant float4* kernelSamples [[buffer(0)]],
    constant SSAOUniforms& u [[buffer(1)]]
) {
    constexpr sampler clampPoint(filter::nearest, address::clamp_to_edge);
    constexpr sampler tilePoint(filter::nearest, address::repeat);

    float hwDepth = depthTex.sample(clampPoint, in.uv).r;
    if (hwDepth >= 0.9999) {
        return half(1.0);
    }

    float3 fragPos = reconstructViewPos(in.uv, hwDepth, u.invProjection);
    float fragDepth = -fragPos.z;
    float3 N = normalize(float3(normalTex.sample(clampPoint, in.uv).xyz) * 2.0 - 1.0);

    // 4x4 per-pixel tangent rotation converts banding into high-frequency noise.
    float2 noiseUV = (in.uv / u.halfResInvSize) * 0.25;
    float3 randVec = float3(rotTile4x4.sample(tilePoint, noiseUV).xy * 2.0 - 1.0, 0.0);
    float3 T = normalize(randVec - N * dot(randVec, N));
    float3 B = cross(N, T);

    float occlusion = 0.0;
    for (uint i = 0; i < u.sampleCount; ++i) {
        float3 k = kernelSamples[i].xyz;
        float3 samplePos = fragPos + (T * k.x + B * k.y + N * k.z) * u.radius;
        float4 clip = u.projection * float4(samplePos, 1.0);
        float2 sampleUV = clip.xy / max(clip.w, 1e-6);
        sampleUV = float2(sampleUV.x * 0.5 + 0.5, 0.5 - sampleUV.y * 0.5);

        if (any(sampleUV < 0.0) || any(sampleUV > 1.0)) {
            continue;
        }

        float sampleHwDepth = depthTex.sample(clampPoint, sampleUV).r;
        float3 occPos = reconstructViewPos(sampleUV, sampleHwDepth, u.invProjection);
        float occDepth = -occPos.z;
        float sampleDepth = -samplePos.z;

        if (occDepth + u.bias < sampleDepth) {
            // Range-check smoothstep eliminates dark halos around foreground silhouettes.
            float rangeCheck = smoothstep(0.0, 1.0, u.radius / max(abs(fragDepth - occDepth), 1e-5));
            occlusion += rangeCheck;
        }
    }

    float ao = clamp(1.0 - (occlusion / float(u.sampleCount)) * u.intensity, 0.0, 1.0);
    return half(ao);
}

// Pass 2: Separable 5-tap depth-aware bilateral blur (run horizontally, then vertically).
fragment half ssaoBilateralBlur1DFragment(
    FullscreenOut in [[stage_in]],
    texture2d<half>  aoTex [[texture(0)]],
    texture2d<float> linearDepthTex [[texture(1)]],
    constant float2& axisStep [[buffer(0)]],      // (invW, 0) or (0, invH)
    constant SSAOUniforms& u [[buffer(1)]]
) {
    constexpr sampler clampLinear(filter::nearest, address::clamp_to_edge);
    constexpr float spatialW[5] = { 0.12, 0.22, 0.32, 0.22, 0.12 };

    float centerDepth = linearDepthTex.sample(clampLinear, in.uv).r;
    half centerAO = aoTex.sample(clampLinear, in.uv).r;
    float sumAO = 0.0;
    float sumW = 0.0;

    for (int i = -2; i <= 2; ++i) {
        float2 tapUV = in.uv + axisStep * float(i);
        float tapDepth = linearDepthTex.sample(clampLinear, tapUV).r;
        float tapAO = float(aoTex.sample(clampLinear, tapUV).r);
        float dz = abs(tapDepth - centerDepth) / max(u.depthSigma, 1e-4);
        float w = spatialW[i + 2] * exp(-(dz * dz));
        sumAO += tapAO * w;
        sumW += w;
    }

    return sumW > 1e-5 ? half(sumAO / sumW) : centerAO;
}
