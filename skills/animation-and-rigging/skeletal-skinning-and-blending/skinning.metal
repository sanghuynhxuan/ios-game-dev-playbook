// NOT COMPILE-CHECKED (the Metal toolchain was not installed where this was written).
#include <metal_stdlib>
using namespace metal;

struct SkinnedVertexIn {
    float3 position     [[attribute(0)]];
    float3 normal       [[attribute(1)]];
    ushort4 jointIndex  [[attribute(2)]];
    float4 jointWeight  [[attribute(3)]];
};

struct FrameUniforms {
    float4x4 viewProjection;
    float4x4 modelMatrix;
};

struct VertexOut {
    float4 clipPosition [[position]];
    float3 worldPosition;
    float3 worldNormal;
};

// 4-bone Linear Blend Skinning (LBS) vertex shader.
// Expects skinPalette[j] = worldJoint[j] * inverseBind[j] uploaded in buffer(1).
vertex VertexOut lbsSkinnedVertex(
    SkinnedVertexIn in                 [[stage_in]],
    constant float4x4 *skinPalette     [[buffer(1)]],
    constant FrameUniforms &uniforms   [[buffer(2)]]
) {
    // Defensive normalization avoids collapse or stretch if authored weights drift from 1.0.
    float4 w = max(in.jointWeight, float4(0.0));
    float wSum = w.x + w.y + w.z + w.w;
    w = (wSum > 1e-6) ? (w / wSum) : float4(1.0, 0.0, 0.0, 0.0);

    float4x4 skinMatrix =
        skinPalette[in.jointIndex.x] * w.x +
        skinPalette[in.jointIndex.y] * w.y +
        skinPalette[in.jointIndex.z] * w.z +
        skinPalette[in.jointIndex.w] * w.w;

    float4 skinnedPos = skinMatrix * float4(in.position, 1.0);
    float3x3 skinUpper = float3x3(
        skinMatrix[0].xyz,
        skinMatrix[1].xyz,
        skinMatrix[2].xyz
    );
    // For rigid or uniformly scaled bones, upper 3x3 matches the inverse-transpose up to scale.
    float3 skinnedNormal = normalize(skinUpper * in.normal);

    float4 worldPos = uniforms.modelMatrix * skinnedPos;
    float3x3 modelUpper = float3x3(
        uniforms.modelMatrix[0].xyz,
        uniforms.modelMatrix[1].xyz,
        uniforms.modelMatrix[2].xyz
    );

    VertexOut out;
    out.clipPosition = uniforms.viewProjection * worldPos;
    out.worldPosition = worldPos.xyz;
    out.worldNormal = normalize(modelUpper * skinnedNormal);
    return out;
}
