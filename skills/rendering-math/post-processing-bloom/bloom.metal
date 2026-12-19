// NOT compile-checked (the Metal toolchain was missing where this was written). Mirrors Bloom.swift.
#include <metal_stdlib>
using namespace metal;

struct BloomParams { float threshold; float knee; float intensity; float2 texelDir; };

kernel void brightPass(texture2d<float, access::read>  src [[texture(0)]],
                       texture2d<float, access::write> dst [[texture(1)]],
                       constant BloomParams& p [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float3 c = src.read(gid).rgb;
    float lum = max(c.r, max(c.g, c.b));
    float soft = clamp(lum - p.threshold + p.knee, 0.0, 2.0 * p.knee);
    soft = soft * soft / (4.0 * p.knee + 1e-5);
    float contribution = max(soft, lum - p.threshold) / max(lum, 1e-5);
    dst.write(float4(c * contribution, 1.0), gid);
}

// One pass of a separable blur: run once with texelDir = (1/w, 0), once with (0, 1/h).
// 9 taps using bilinear sampling covers 17 texels (offsets and weights are the classic linear-sampling trick).
constant float kOffsets[5] = {0.0, 1.3846153846, 3.2307692308, 5.0769230769, 6.9230769231};
constant float kWeights[5] = {0.2270270270, 0.3162162162, 0.0702702703, 0.0162162162, 0.0013513514};
fragment float4 blurFrag(float4 pos [[position]], texture2d<float> src [[texture(0)]],
                         sampler s [[sampler(0)]], constant BloomParams& p [[buffer(0)]],
                         float2 uv [[stage_in]]) {
    float3 sum = src.sample(s, uv).rgb * kWeights[0];
    for (int i = 1; i < 5; ++i) {
        sum += src.sample(s, uv + p.texelDir * kOffsets[i]).rgb * kWeights[i];
        sum += src.sample(s, uv - p.texelDir * kOffsets[i]).rgb * kWeights[i];
    }
    return float4(sum, 1.0);
}

// Composite in linear HDR, then tone map once at the very end.
float3 compositeAndTonemap(float3 scene, float3 glow, float intensity) {
    float3 c = scene + glow * intensity;
    c *= 0.8;
    return saturate((c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14));   // ACES fit (Narkowicz)
}
