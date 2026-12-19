// NOT COMPILE-CHECKED (the Metal toolchain was not installed where this was written).
#include <metal_stdlib>
using namespace metal;

struct FrameUniforms {
    float4x4 viewProj;
    float4x4 model;
    float3x3 normalMatrix;
    float3 cameraPos;
    float tanHalfFovY;
    float viewportHeight;
    float outlinePixels;
    float minWorldWidth;
    float maxWorldWidth;
    float3 lightDir;
    float rimPower;
    float rimThreshold;
    float rimSoftness;
    float rimLightGating;
    float toonSoftness;
    int toonBands;
};

struct VertexIn {
    float3 position     [[attribute(0)]];
    float3 normal       [[attribute(1)]];
    float3 smoothNormal [[attribute(2)]]; // pre-welded averaged normal for crack-free hull extrusion
    float3 albedo       [[attribute(3)]];
};

struct HullVertexOut {
    float4 clipPos [[position]];
};

struct ToonVertexOut {
    float4 clipPos  [[position]];
    float3 worldPos;
    float3 worldN;
    float3 albedo;
};

// Pass 1: Inverted-hull outline (render with front-face culling so only back-faces appear as ink).
vertex HullVertexOut hullVertex(VertexIn in [[stage_in]],
                                constant FrameUniforms& u [[buffer(1)]]) {
    float3 worldPos = (u.model * float4(in.position, 1.0)).xyz;
    float3 smoothN  = normalize(u.normalMatrix * in.smoothNormal);
    float dist = max(0.001, length(worldPos - u.cameraPos));
    float worldPerPixel = (2.0 * dist * u.tanHalfFovY) / max(1.0, u.viewportHeight);
    float width = clamp(worldPerPixel * u.outlinePixels, u.minWorldWidth, u.maxWorldWidth);

    HullVertexOut out;
    out.clipPos = u.viewProj * float4(worldPos + smoothN * width, 1.0);
    return out;
}

fragment float4 hullFragment() {
    return float4(0.05, 0.06, 0.09, 1.0);
}

// Pass 2: Quantized toon diffuse + light-gated Fresnel rim.
vertex ToonVertexOut toonVertex(VertexIn in [[stage_in]],
                                constant FrameUniforms& u [[buffer(1)]]) {
    ToonVertexOut out;
    float4 wp = u.model * float4(in.position, 1.0);
    out.clipPos = u.viewProj * wp;
    out.worldPos = wp.xyz;
    out.worldN = normalize(u.normalMatrix * in.normal);
    out.albedo = in.albedo;
    return out;
}

fragment float4 toonFragment(ToonVertexOut in [[stage_in]],
                             constant FrameUniforms& u [[buffer(1)]]) {
    float3 N = normalize(in.worldN);
    float3 V = normalize(u.cameraPos - in.worldPos);
    float3 L = normalize(u.lightDir);

    float ndotl = dot(N, L);
    float clamped = clamp(ndotl, 0.0, 1.0);
    float halfSoft = u.toonSoftness * 0.5;
    float bandSum = 0.0;
    for (int k = 1; k < u.toonBands; ++k) {
        float th = float(k) / float(u.toonBands);
        bandSum += (halfSoft <= 1e-5)
            ? step(th, clamped)
            : smoothstep(th - halfSoft, th + halfSoft, clamped);
    }
    float band = bandSum / float(max(1, u.toonBands - 1));

    float3 shadowTint = float3(0.22, 0.26, 0.40) * in.albedo;
    float3 diffuse = mix(shadowTint, in.albedo, band);

    float fresnel = pow(1.0 - clamp(dot(N, V), 0.0, 1.0), u.rimPower);
    float rimMask = smoothstep(u.rimThreshold - u.rimSoftness * 0.5,
                               u.rimThreshold + u.rimSoftness * 0.5,
                               fresnel);
    float gate = mix(1.0, smoothstep(-0.15, 0.35, ndotl), u.rimLightGating);
    float3 color = diffuse + float3(0.92, 0.96, 1.0) * (rimMask * gate * 0.65);
    return float4(color, 1.0);
}

// Optional Pass 3: Screen-space 3x3 Sobel edge detector on linear depth + view-normal textures.
kernel void sobelEdgeKernel(texture2d<float, access::read> depthTex   [[texture(0)]],
                            texture2d<float, access::read> normalTex  [[texture(1)]],
                            texture2d<float, access::read> colorTex   [[texture(2)]],
                            texture2d<float, access::write> outTex    [[texture(3)]],
                            uint2 gid [[thread_position_in_grid]]) {
    uint w = outTex.get_width();
    uint h = outTex.get_height();
    if (gid.x >= w || gid.y >= h) return;

    const float kx[9] = { -1, 0, 1, -2, 0, 2, -1, 0, 1 };
    const float ky[9] = { -1, -2, -1, 0, 0, 0, 1, 2, 1 };

    float cDepth = max(depthTex.read(gid).r, 1e-4);
    float gxD = 0.0, gyD = 0.0;
    float3 gxN = float3(0.0), gyN = float3(0.0);

    int idx = 0;
    for (int dy = -1; dy <= 1; ++dy) {
        for (int dx = -1; dx <= 1; ++dx) {
            uint2 p = uint2(clamp(int(gid.x) + dx, 0, int(w) - 1),
                            clamp(int(gid.y) + dy, 0, int(h) - 1));
            float d = depthTex.read(p).r;
            float3 n = normalTex.read(p).xyz * 2.0 - 1.0;
            gxD += d * kx[idx];
            gyD += d * ky[idx];
            gxN += n * kx[idx];
            gyN += n * ky[idx];
            idx++;
        }
    }

    float dEdge = sqrt(gxD * gxD + gyD * gyD) / cDepth;
    float nEdge = sqrt(dot(gxN, gxN) + dot(gyN, gyN));
    float mask = max(smoothstep(0.10, 0.20, dEdge), smoothstep(0.55, 0.75, nEdge));

    float3 base = colorTex.read(gid).rgb;
    float3 ink = float3(0.05, 0.06, 0.09);
    outTex.write(float4(mix(base, ink, mask), 1.0), gid);
}
