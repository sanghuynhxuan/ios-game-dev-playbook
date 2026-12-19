// NOT COMPILE-CHECKED (the Metal toolchain was not installed where this was written).

#include <metal_stdlib>
using namespace metal;

struct SkyFogUniforms {
    float3 sunDirection;       // Unit vector toward the sun
    float  sunAngularRadius;   // Radians (e.g. 0.030)
    float  mieAnisotropy;      // Henyey-Greenstein g (e.g. 0.78)
    float  mieStrength;        // Forward-scatter halo weight
    float  sunDiscIntensity;   // Disc HDR brightness
    float  horizonExponent;    // Horizon-to-zenith falloff power
    float  fogBaseDensity;     // Height fog density at baseHeight
    float  fogHeightFalloff;   // Exponential vertical decay rate
    float  fogBaseHeight;      // World Y altitude of valley floor
    float  _pad0;
};

struct SkyVertexOut {
    float4 position [[position]];
    float3 viewDir;
};

inline float hgPhase(float cosTheta, float g) {
    float g2 = g * g;
    float denom = max(1.0 + g2 - 2.0 * g * cosTheta, 1e-4);
    return (1.0 - g2) / (4.0 * M_PI_F * pow(denom, 1.5));
}

inline void atmosphericPalette(
    float sunAlt,
    thread float3& zenith,
    thread float3& horizon,
    thread float3& sunTint,
    thread float& sunsetWeight
) {
    float dayWeight = smoothstep(-0.08, 0.35, sunAlt);
    float sunsetPeak = exp(-pow((sunAlt - 0.03) / 0.15, 2.0));
    sunsetWeight = sunsetPeak * smoothstep(-0.22, -0.02, sunAlt);

    float3 nightZ = float3(0.012, 0.018, 0.068);
    float3 nightH = float3(0.042, 0.062, 0.145);
    float3 dayZ   = float3(0.065, 0.245, 0.720);
    float3 dayH   = float3(0.540, 0.750, 0.945);
    float3 setZ   = float3(0.110, 0.140, 0.360);
    float3 setH   = float3(0.980, 0.420, 0.130);

    zenith  = mix(mix(nightZ, dayZ, dayWeight), setZ, sunsetWeight * 0.85);
    horizon = mix(mix(nightH, dayH, dayWeight), setH, sunsetWeight * 0.92);
    sunTint = mix(float3(1.00, 0.46, 0.16), float3(1.00, 0.96, 0.88), smoothstep(0.02, 0.38, sunAlt));
}

inline float3 evaluateAnalyticSky(float3 viewDir, constant SkyFogUniforms& u, bool includeDisc) {
    float3 v = normalize(viewDir);
    float3 s = normalize(u.sunDirection);
    float3 zenith, horizon, sunTint;
    float sunsetWeight = 0.0;
    atmosphericPalette(s.y, zenith, horizon, sunTint, sunsetWeight);

    float up = max(0.0, v.y);
    float horizonBand = pow(1.0 - up, u.horizonExponent);
    float3 col = mix(zenith, horizon, horizonBand);

    float cosTheta = clamp(dot(v, s), -1.0, 1.0);
    float sunAbove = smoothstep(-0.08, 0.05, s.y);

    if (sunsetWeight > 1e-4) {
        float glow = pow(max(0.0, cosTheta), 3.0) * pow(1.0 - up, 2.2) * sunsetWeight;
        col += float3(0.75, 0.28, 0.06) * glow;
    }

    if (sunAbove > 1e-4) {
        float mie = min(hgPhase(cosTheta, u.mieAnisotropy), 8.0) * u.mieStrength * sunAbove;
        col += sunTint * mie;
    }

    if (includeDisc && sunAbove > 1e-4) {
        float disc = smoothstep(cos(u.sunAngularRadius * 1.35), cos(u.sunAngularRadius * 0.82), cosTheta) * sunAbove;
        col += sunTint * (disc * u.sunDiscIntensity);
    }
    return max(col, float3(0.0));
}

// Analytical exponential height fog composite function for opaque terrain/objects.
inline float3 applyExponentialHeightFog(
    float3 surfaceColor,
    float3 cameraPos,
    float3 worldPos,
    constant SkyFogUniforms& u
) {
    float3 delta = worldPos - cameraPos;
    float dist = length(delta);
    if (dist < 1e-5 || u.fogBaseDensity <= 0.0) {
        return surfaceColor;
    }

    float b = max(u.fogHeightFalloff, 0.0);
    float y0 = cameraPos.y - u.fogBaseHeight;
    float bdy = b * delta.y;

    float opticalDepth;
    if (abs(bdy) < 1e-4) {
        opticalDepth = u.fogBaseDensity * dist * exp(clamp(-b * (y0 + 0.5 * delta.y), -40.0, 40.0));
    } else {
        float factor = (1.0 - exp(clamp(-bdy, -40.0, 40.0))) / bdy;
        opticalDepth = u.fogBaseDensity * dist * exp(clamp(-b * y0, -40.0, 40.0)) * factor;
    }

    float fogFactor = clamp(1.0 - exp(-max(opticalDepth, 0.0)), 0.0, 1.0);
    float3 viewDir = delta / dist;
    float3 horizonDir = normalize(float3(viewDir.x, max(0.0, viewDir.y * 0.25), viewDir.z));
    float3 fogCol = evaluateAnalyticSky(horizonDir, u, false);

    float3 s = normalize(u.sunDirection);
    float sunAbove = smoothstep(-0.08, 0.05, s.y);
    float3 zTmp, hTmp, sunTint;
    float setTmp;
    atmosphericPalette(s.y, zTmp, hTmp, sunTint, setTmp);
    fogCol += sunTint * (pow(max(0.0, dot(viewDir, s)), 5.0) * 0.35 * sunAbove);

    return mix(surfaceColor, fogCol, fogFactor);
}

fragment half4 skyDomeFragment(
    SkyVertexOut in [[stage_in]],
    constant SkyFogUniforms& u [[buffer(0)]]
) {
    float3 radiance = evaluateAnalyticSky(in.viewDir, u, true);
    return half4(half3(radiance), half(1.0));
}
