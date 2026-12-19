// Lighting and post-processing snippets in Metal. Compile check:
//   xcrun -sdk macosx metal -c Lighting.metal -o /tmp/Lighting.air
#include <metal_stdlib>
using namespace metal;

// 1) Cap spot/point light contribution per material. Without a cap, a flashlight blows the
//    top of every nearby prop to white no matter how you scale the intensity.
inline float3 capLight(float3 lit, float ceiling) {
    float m = max(lit.r, max(lit.g, lit.b));
    return lit * min(1.0, ceiling / max(m, 1e-4));          // keeps hue, limits brightness
}

// 2) Glow layers add up. Fade opacity with radius so a huge area effect does not whiteout.
inline float areaGlowAlpha(float base, float radius, float refRadius) {
    return base * min(1.0, refRadius / max(radius, 1e-3));
}

// 3) Soft point-light falloff with a finite range (no infinite tails, cheap to cull).
inline float attenuate(float dist, float range) {
    float x = saturate(1.0 - pow(dist / range, 4.0));
    return x * x / (dist * dist + 1.0);
}

// 4) Tone map exactly ONCE, at the end, from an HDR (half float) target.
//    Everything before this may exceed 1.0 (bloom feeds on that).
inline float3 acesFilm(float3 x) {
    const float a = 2.51, b = 0.03, c = 2.43, d = 0.59, e = 0.14;
    return saturate((x * (a * x + b)) / (x * (c * x + d) + e));
}

fragment float4 composite(float4 pos [[position]],
                          texture2d<half> hdr   [[texture(0)]],
                          texture2d<half> bloom [[texture(1)]],
                          constant float &exposure [[buffer(0)]],
                          constant float &bloomAmt [[buffer(1)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = pos.xy / float2(hdr.get_width(), hdr.get_height());
    float3 c = float3(hdr.sample(s, uv).rgb) + bloomAmt * float3(bloom.sample(s, uv).rgb);
    c = acesFilm(c * exposure);                              // single tone map
    return float4(pow(c, float3(1.0 / 2.2)), 1.0);           // single gamma, never twice
}

// 5) Flipbook particle: a painted sprite sheet beats a flat dot. 4x4 frames, blended by age.
inline float4 flipbook(texture2d<float> sheet, float2 uv, float age01) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float f = age01 * 15.0; int i0 = int(floor(f)); int i1 = min(i0 + 1, 15);
    float2 c0 = (float2(i0 % 4, i0 / 4) + uv) / 4.0, c1 = (float2(i1 % 4, i1 / 4) + uv) / 4.0;
    return mix(sheet.sample(s, c0), sheet.sample(s, c1), fract(f));  // smooth between frames
}
