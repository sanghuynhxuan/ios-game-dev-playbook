// NOT COMPILE-CHECKED (the Metal toolchain was not installed where this was written).
#include <metal_stdlib>
using namespace metal;

struct DecalUniforms {
    float4x4 invDecalModel;   // transforms world pos into unit OBB local space [-0.5, 0.5]^3
    float4x4 invViewProj;     // reconstructs world pos from NDC + depth
    float3 projNormal;        // decal projection up-axis in world space (e.g. (0, 1, 0))
    float cosFullAngle;       // e.g. cos(30 deg)
    float cosMaxAngle;        // e.g. cos(70 deg)
    float depthEdgeFade;      // fade near +/-0.5 local Y
    float2 viewportSize;
};

struct DecalVertexOut {
    float4 clipPos [[position]];
};

// Deferred / screen-space OBB decal fragment pass: reads scene depth + world-normal G-buffer.
fragment float4 projectedDecalFragment(DecalVertexOut in [[stage_in]],
                                       texture2d<float> depthTex  [[texture(0)]],
                                       texture2d<float> normalTex [[texture(1)]],
                                       texture2d<float> decalTex  [[texture(2)]],
                                       sampler linearSamp         [[sampler(0)]],
                                       constant DecalUniforms& u  [[buffer(0)]]) {
    float2 screenUV = in.clipPos.xy / u.viewportSize;
    float depth = depthTex.sample(linearSamp, screenUV).r;

    // Reconstruct world position from depth buffer (Metal NDC z in [0, 1]).
    float4 ndc = float4(screenUV.x * 2.0 - 1.0, (1.0 - screenUV.y) * 2.0 - 1.0, depth, 1.0);
    float4 worldH = u.invViewProj * ndc;
    float3 worldPos = worldH.xyz / max(worldH.w, 1e-6);

    float3 localPos = (u.invDecalModel * float4(worldPos, 1.0)).xyz;
    if (any(abs(localPos) > float3(0.5))) {
        discard_fragment();
    }

    float3 surfN = normalize(normalTex.sample(linearSamp, screenUV).xyz * 2.0 - 1.0);
    float angleAlpha = smoothstep(u.cosMaxAngle, u.cosFullAngle, dot(surfN, normalize(u.projNormal)));
    if (angleAlpha <= 1e-4) {
        discard_fragment();
    }

    float depthAlpha = (u.depthEdgeFade > 1e-5)
        ? (1.0 - smoothstep(0.5 - u.depthEdgeFade, 0.5, abs(localPos.y)))
        : 1.0;

    float2 decalUV = float2(localPos.x + 0.5, localPos.z + 0.5);
    float4 tex = decalTex.sample(linearSamp, decalUV);
    return float4(tex.rgb, tex.a * angleAlpha * depthAlpha);
}

// Cheap forward-rendered grounded blob shadow quad (alpha-blended over floor).
struct BlobUniforms {
    float4x4 viewProj;
    float3 casterPos;         // world XZ + ground Y
    float heightAboveGround;
    float baseRadius;
    float radiusSpreadPerMeter;
    float baseOpacity;
    float maxShadowHeight;
    float3 cameraPos;
    float baseDepthBias;
};

struct BlobVertOut {
    float4 clipPos [[position]];
    float2 quadLocal;         // [-1, 1]^2 across shadow quad
    float opacityScale;
};

vertex BlobVertOut blobShadowVertex(uint vid [[vertex_id]],
                                    constant BlobUniforms& u [[buffer(0)]]) {
    const float2 corners[4] = {
        float2(-1.0, -1.0), float2(1.0, -1.0),
        float2(-1.0,  1.0), float2(1.0,  1.0)
    };
    float2 q = corners[vid & 3];

    float h = max(0.0, u.heightAboveGround);
    float heightT = clamp(h / max(u.maxShadowHeight, 0.1), 0.0, 1.0);
    float radius = u.baseRadius + u.radiusSpreadPerMeter * h;
    float heightFactor = (u.heightAboveGround >= u.maxShadowHeight) ? 0.0 : pow(1.0 - heightT, 1.35);

    float3 worldPos = float3(u.casterPos.x + q.x * radius, u.casterPos.y, u.casterPos.z + q.y * radius);
    float dist = length(worldPos - u.cameraPos);
    worldPos.y += u.baseDepthBias + dist * 0.0005;

    BlobVertOut out;
    out.clipPos = u.viewProj * float4(worldPos, 1.0);
    out.quadLocal = q;
    out.opacityScale = u.baseOpacity * heightFactor;
    return out;
}

fragment float4 blobShadowFragment(BlobVertOut in [[stage_in]]) {
    float u = length(in.quadLocal);
    if (u >= 1.0 || in.opacityScale <= 1e-4) {
        discard_fragment();
    }
    float gauss = exp(-3.2 * u * u);
    float window = 1.0 - smoothstep(0.68, 1.0, u);
    float alpha = in.opacityScale * gauss * window;
    return float4(0.02, 0.03, 0.05, alpha);
}
