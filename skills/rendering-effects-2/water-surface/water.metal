// NOT COMPILE-CHECKED (the Metal toolchain was not installed where this was written).
#include <metal_stdlib>
using namespace metal;

struct WaveParams {
    float2 direction;
    float amplitude;
    float wavelength;
    float steepness;
    float speedScale;
    float2 _pad;
};

struct WaterUniforms {
    float4x4 viewProj;
    float4x4 model;
    float3 cameraPos;
    float time;
    float3 sunDir;
    float foamDepth;
    float3 absorptionRGB;
    float f0;
    float3 shallowTint;
    float sunShininess;
    float3 deepColor;
    float sunIntensity;
    WaveParams waves[4];
};

struct VertexIn {
    float3 position [[attribute(0)]];
};

struct WaterVertexOut {
    float4 clipPos  [[position]];
    float3 worldPos;
    float3 worldN;
    float2 restXZ;
};

vertex WaterVertexOut waterVertex(VertexIn in [[stage_in]],
                                  constant WaterUniforms& u [[buffer(1)]]) {
    float2 xz = (u.model * float4(in.position, 1.0)).xz;
    float3 pos = float3(xz.x, 0.0, xz.y);
    float3 dPdx = float3(1.0, 0.0, 0.0);
    float3 dPdz = float3(0.0, 0.0, 1.0);

    for (int i = 0; i < 4; ++i) {
        WaveParams w = u.waves[i];
        float k = 6.2831853 / max(w.wavelength, 0.05);
        float omega = sqrt(9.81 * k) * w.speedScale;
        float2 d = normalize(w.direction);
        float phase = k * dot(d, xz) - omega * u.time;
        float s = sin(phase);
        float c = cos(phase);

        float horiz = (w.steepness / k) * c;
        pos.x += d.x * horiz;
        pos.y += w.amplitude * s;
        pos.z += d.y * horiz;

        dPdx += float3(-w.steepness * d.x * d.x * s,  k * w.amplitude * d.x * c, -w.steepness * d.x * d.y * s);
        dPdz += float3(-w.steepness * d.x * d.y * s,  k * w.amplitude * d.y * c, -w.steepness * d.y * d.y * s);
    }

    WaterVertexOut out;
    out.worldPos = pos;
    out.worldN = normalize(cross(dPdz, dPdx));
    out.restXZ = xz;
    out.clipPos = u.viewProj * float4(pos, 1.0);
    return out;
}

fragment float4 waterFragment(WaterVertexOut in [[stage_in]],
                              texture2d<float> sceneColorTex [[texture(0)]],
                              texture2d<float> sceneDepthTex [[texture(1)]],
                              texture2d<float> foamNoiseTex  [[texture(2)]],
                              sampler linearSamp             [[sampler(0)]],
                              constant WaterUniforms& u      [[buffer(0)]]) {
    float2 screenUV = in.clipPos.xy / float2(sceneColorTex.get_width(), sceneColorTex.get_height());
    float seabedDepth = sceneDepthTex.sample(linearSamp, screenUV).r;
    float waterDepth = max(0.0, seabedDepth - in.clipPos.w);

    float3 N = normalize(in.worldN);
    float3 V = normalize(u.cameraPos - in.worldPos);
    float3 L = normalize(u.sunDir);

    // Beer-Lambert exponential absorption along water column.
    float3 transmittance = exp(-waterDepth * u.absorptionRGB);
    float3 seabed = sceneColorTex.sample(linearSamp, screenUV).rgb;
    float3 scatter = mix(u.deepColor, u.shallowTint, transmittance.g);
    float3 refracted = seabed * transmittance + scatter * (1.0 - transmittance);

    // Schlick Fresnel reflection of sky.
    float cosTheta = clamp(dot(N, V), 0.0, 1.0);
    float fresnel = u.f0 + (1.0 - u.f0) * pow(1.0 - cosTheta, 5.0);
    float3 skyColor = mix(float3(0.55, 0.74, 0.94), float3(0.18, 0.36, 0.68), clamp(reflect(-V, N).y, 0.0, 1.0));
    float3 color = mix(refracted, skyColor, fresnel);

    // Blinn-Phong sun glitter.
    float3 H = normalize(V + L);
    float glitter = pow(max(dot(N, H), 0.0), u.sunShininess) * u.sunIntensity * step(0.0, dot(N, L));
    color += float3(1.0, 0.95, 0.84) * glitter;

    // Shoreline depth-fade foam.
    float proximity = 1.0 - smoothstep(0.0, u.foamDepth, waterDepth);
    float nFoam = foamNoiseTex.sample(linearSamp, in.restXZ * 0.4 + float2(u.time * 0.05, -u.time * 0.03)).r;
    float foamMask = smoothstep(0.32, 0.68, proximity * 0.95 + nFoam * 0.35 - 0.15) * step(waterDepth, u.foamDepth);
    color = mix(color, float3(0.95, 0.97, 0.99), foamMask);

    return float4(color, 1.0);
}
