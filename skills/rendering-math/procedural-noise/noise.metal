// NOT compile-checked (the Metal toolchain was missing where this was written). Mirrors Noise.swift (value noise + fBm).
#include <metal_stdlib>
using namespace metal;

inline uint hash2(int2 p, uint seed) {
    uint h = uint(p.x) * 0x27d4eb2du ^ uint(p.y) * 0x165667b1u ^ seed * 0x9e3779b1u;
    h ^= h >> 15; h *= 0x85ebca6bu; h ^= h >> 13; h *= 0xc2b2ae35u; h ^= h >> 16;
    return h;
}
inline float rand01(int2 p, uint seed) { return float(hash2(p, seed) >> 8) / 16777216.0; }
inline float quintic(float t) { return t * t * t * (t * (t * 6.0 - 15.0) + 10.0); }

float valueNoise(float2 p, uint seed) {
    int2 i = int2(floor(p));
    float2 f = p - float2(i);
    float2 u = float2(quintic(f.x), quintic(f.y));
    float a = rand01(i, seed), b = rand01(i + int2(1, 0), seed);
    float c = rand01(i + int2(0, 1), seed), d = rand01(i + int2(1, 1), seed);
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(float2 p, int octaves, uint seed) {
    float amp = 1.0, sum = 0.0, norm = 0.0;
    for (int o = 0; o < octaves; ++o) {
        sum += amp * valueNoise(p, seed + uint(o) * 101u);
        norm += amp; amp *= 0.5; p *= 2.0;
    }
    return sum / norm;
}

kernel void noiseTexture(texture2d<float, access::write> out [[texture(0)]], constant float& scale [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    float v = fbm(float2(gid) / float(out.get_width()) * scale, 5, 1u);
    out.write(float4(v, v, v, 1.0), gid);
}
