// NOT COMPILE-CHECKED (the Metal toolchain was not installed where this was written).
#include <metal_stdlib>
using namespace metal;

struct DissolveUniforms {
    float progress;       // 0.0 = fully solid, 1.0 = fully dissolved
    float edgeWidth;      // glowing ember band width in noise units
    float charWidth;      // charred soot band width just inside solid region
    float noiseScale;
    float3 glowCoreHDR;   // e.g. (12.0, 5.5, 1.4)
    float3 glowOuterHDR;  // e.g. (5.5, 1.0, 0.08)
    float3 charTint;      // e.g. (0.07, 0.05, 0.04)
    float3 lightDir;
};

struct VertexOut {
    float4 clipPos [[position]];
    float3 worldPos;
    float3 worldN;
    float2 uv;
};

static inline float3 acesFilmic(float3 x) {
    x = max(x, float3(0.0));
    const float a = 2.51;
    const float b = 0.03;
    const float c = 2.43;
    const float d = 0.59;
    const float e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

fragment float4 dissolveFragment(VertexOut in [[stage_in]],
                                 texture2d<float> albedoTex [[texture(0)]],
                                 texture2d<float> noiseTex  [[texture(1)]],
                                 sampler linearSamp         [[sampler(0)]],
                                 constant DissolveUniforms& u [[buffer(0)]]) {
    float progress = clamp(u.progress, 0.0, 1.0);
    float totalBand = max(0.0, u.edgeWidth) + max(0.0, u.charWidth);
    float cut = progress * (1.0 + totalBand) - totalBand;

    float noiseVal = noiseTex.sample(linearSamp, in.uv * u.noiseScale).r;
    if (progress >= 1.0 || noiseVal < cut) {
        discard_fragment();
    }

    float3 N = normalize(in.worldN);
    float3 L = normalize(u.lightDir);
    float3 albedo = albedoTex.sample(linearSamp, in.uv).rgb;
    float3 litBase = albedo * (0.20 + 0.80 * max(dot(N, L), 0.0));

    float dist = noiseVal - cut;
    float glow = (u.edgeWidth > 1e-5) ? (1.0 - smoothstep(0.0, u.edgeWidth, dist)) : 0.0;

    float charFactor = 0.0;
    if (u.charWidth > 1e-5) {
        float enter = smoothstep(max(0.0, u.edgeWidth * 0.75), u.edgeWidth, dist);
        float exit  = 1.0 - smoothstep(u.edgeWidth, u.edgeWidth + u.charWidth, dist);
        charFactor = enter * exit;
    }

    float3 surface = mix(litBase, u.charTint, charFactor * 0.85);
    float3 ember = mix(u.glowOuterHDR, u.glowCoreHDR, glow * glow);
    float3 hdr = surface * (1.0 - glow * 0.6) + ember * glow;

    // Tone map inline if rendering to LDR target; skip acesFilmic if writing into an HDR bloom target.
    float3 ldr = acesFilmic(hdr);
    return float4(ldr, 1.0);
}
