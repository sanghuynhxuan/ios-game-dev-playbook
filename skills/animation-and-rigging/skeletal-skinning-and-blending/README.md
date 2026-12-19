# Skeletal Skinning and Pose Blending (4-Bone LBS)

![4-Bone Linear Blend Skinning and Shortest-Arc Crossfade](media/skinning.png)

## What it is

A dependency-free Swift (`simd`) skeletal animation core implementing a topologically sorted joint hierarchy, precomputed inverse-bind matrices, forward-kinematics (FK) pose evaluation, skinning palette generation (`worldJoint * inverseBind`), 4-bone Linear Blend Skinning (LBS) for positions and normals, and shortest-arc quaternion crossfading between animation clips. An accompanying Metal vertex shader (`skinning.metal`) demonstrates the GPU side of the 4-bone LBS transform; note that `skinning.metal` is **not compile-checked** because the Metal toolchain was not installed where this skill was written.

## When to use / when not

**Use it when:**
- Driving articulated 3D/2.5D characters, weapons, or creatures from keyframed animation clips with smooth crossfades between actions (Idle -> Walk -> Attack).
- Building a CPU reference skinner for automated unit tests, hit-box/socket queries, or software skinning fallback, while uploading the exact same `skinPalette` matrix array to Metal for GPU vertex deformation.
- You need deterministic, frame-rate independent pose evaluation without external engine dependencies.

**Do not use it when:**
- Characters twist forearms or shoulders past `120 deg` where Linear Blend Skinning suffers from candy-wrapper volume collapse; switch to Dual Quaternion Skinning (DQS) or add helper twist bones.
- You are animating rigid-only mechanical hierarchies (tanks, turrets, crates) where each sub-mesh attaches to a single joint matrix and per-vertex weight blending is wasted work.

## How it works

### 1. Hierarchy, bind pose, and skinning palette

Joints are stored in topological order (`parentIndex < index`) with local TRS transforms `(translation, rotation, scale)` composed as `local = T * R * S`. Forward kinematics walks the array in one linear pass:

`world[j] = (parent >= 0) ? world[parent] * local[j] : local[j]`

At rig load time, the bind-pose world matrices `bindWorld[j]` are inverted once to produce `inverseBind[j]`. Each frame, the skinning matrix palette transforms vertices from bind-pose mesh space into the joint's local space and back out into the posed world space:

`palette[j] = world[j] * inverseBind[j]`

In the bind pose, `world[j] == bindWorld[j]`, so every palette entry equals the identity matrix (`maxErr = 0.00e+00` measured) and skinned vertices remain unchanged (`posErr = 0.00e+00`, `normErr = 0.00e+00`).

### 2. Normalized 4-bone Linear Blend Skinning

Each vertex carries up to 4 `(jointIndex, weight)` pairs. Before blending, negative weights are clamped to `0` and the 4-vector is divided by `sum(w)` (falling back to `(1, 0, 0, 0)` if `sum <= 1e-6`). The blended transform is:

`M_skin = sum_{k=0..3} w_k * palette[idx_k]`
`p' = (M_skin * float4(p, 1)).xyz`

To keep lighting normals perpendicular to deformed surfaces even under non-uniform bone scale, the CPU deformer transforms normals by `transpose(inverse(upper3x3(M_skin)))` and re-normalizes (yielding `dot(n', t') = 0.00e+00` under a `(2.0, 0.5, 1.0)` scale test).

### 3. Shortest-arc pose crossfade

Crossfading pose `A` into pose `B` by `t in [0, 1]` linearly mixes translation and scale per joint and interpolates rotation via quaternion slerp. Because `q` and `-q` represent the identical 3D rotation, we check `dot(qA, qB)` and negate `qB` whenever the dot product is negative. This guarantees the shortest rotational path and prevents sudden 360-degree joint flips during clip blends (`dot = 1.000000` alignment against the analytic midpoint rotation across opposite-sign inputs).

| Parameter / Metric | Value | Kind | Notes |
| --- | --- | --- | --- |
| Max bone influences per vertex | `4` (`ushort4` + `float4`) | GUESS | Matches standard GPU vertex attributes and glTF/FBX rigs |
| Elbow smoothstep blend band | `x in [0.72, 1.28] m` | GUESS | Smooth sleeve envelope around `1.0 m` elbow joint |
| Weight zero-sum epsilon | `1e-6` | GUESS | Triggers safe `(1, 0, 0, 0)` fallback instead of `NaN` |
| Bind palette identity error | `0.00e+00` | MEASURED | Max elementwise diff across 4-joint arm hierarchy |
| 90 deg rigid rotation max error | `2.41e-07 m` | MEASURED | Across all 74 sleeve vertices |
| 50/50 elbow split midpoint error | `7.45e-09 m` | MEASURED | Exact match to `0.5 * (p0 + p1)` |
| Non-uniform scale normal orthogonality | `0.00e+00` | MEASURED | `abs(dot(n', t'))` under `(2.0, 0.5, 1.0)` scale |
| Negative-dot shortest-arc alignment | `1.000000` | MEASURED | `abs(dot(qMid, qExpected))` across opposite-hemisphere input |
| CPU LBS throughput (`2,000` verts x `500` frames) | `58.8 us/frame` (`34.0 M verts/s`) | MEASURED | Swift `-O`, Apple Silicon laptop class |

## Code walk-through

Core shortest-arc joint blending and 4-bone skinning in `SkeletalSkinning.swift`:

```swift
public static func blend(_ a: JointTransform, _ b: JointTransform, t: Float) -> JointTransform {
    let u = min(max(t, 0.0), 1.0)
    let trans = simd_mix(a.translation, b.translation, SIMD3<Float>(repeating: u))
    let scl = simd_mix(a.scale, b.scale, SIMD3<Float>(repeating: u))
    let qa = simd_normalize(a.rotation)
    var qb = simd_normalize(b.rotation)
    if simd_dot(qa.vector, qb.vector) < 0.0 {
        qb = simd_quatf(vector: -qb.vector)
    }
    return JointTransform(translation: trans, rotation: simd_slerp(qa, qb, u), scale: scl)
}

public static func deformVertex(_ v: SkinnedVertex, palette: [simd_float4x4]) -> DeformedVertex {
    let w = v.normalizedWeights()
    let m0 = palette[Int(v.jointIndices.x)], m1 = palette[Int(v.jointIndices.y)]
    let m2 = palette[Int(v.jointIndices.z)], m3 = palette[Int(v.jointIndices.w)]
    let c0 = m0.columns.0 * w.x + m1.columns.0 * w.y + m2.columns.0 * w.z + m3.columns.0 * w.w
    let c1 = m0.columns.1 * w.x + m1.columns.1 * w.y + m2.columns.1 * w.z + m3.columns.1 * w.w
    let c2 = m0.columns.2 * w.x + m1.columns.2 * w.y + m2.columns.2 * w.z + m3.columns.2 * w.w
    let c3 = m0.columns.3 * w.x + m1.columns.3 * w.y + m2.columns.3 * w.z + m3.columns.3 * w.w
    let skin = simd_float4x4(columns: (c0, c1, c2, c3))
    let p4 = skin * SIMD4<Float>(v.position.x, v.position.y, v.position.z, 1.0)
    let upper = simd_float3x3(columns: (SIMD3(c0.x, c0.y, c0.z), SIMD3(c1.x, c1.y, c1.z), SIMD3(c2.x, c2.y, c2.z)))
    let normalMat = abs(simd_determinant(upper)) > 1e-6 ? simd_transpose(simd_inverse(upper)) : upper
    return DeformedVertex(position: SIMD3(p4.x, p4.y, p4.z), normal: simd_normalize(normalMat * v.normal))
}
```

The matching GPU vertex kernel lives in `skinning.metal` (not compile-checked in this environment).

## Pitfalls

- **Skipping quaternion hemisphere alignment (`dot < 0`):** Exported animation clips routinely flip quaternion signs between keyframes or across two separate clips. Passing opposite-hemisphere quaternions straight into `simd_slerp` spins joints the long way around (up to `360 deg` pop) during crossfades.
- **Trusting authored vertex weights to sum to `1.0`:** Quantized 8-bit weights (`uint8 / 255`) or hand-painted rig exports frequently sum to `0.94` or `1.06`, pulling vertices toward the origin or inflating limbs. Always normalize at load time and defensively in the deformer/shader.
- **Blending world-space matrices instead of local TRS poses:** Linearly interpolating `worldJoint` matrices between two poses shrinks rotating limbs toward their pivot at `t = 0.5`. Always blend local `(translation, rotation, scale)` first, then run forward kinematics once to build the palette.
- **Forgetting topological joint order:** If a child joint appears at a lower index than its parent, single-pass FK reads stale parent matrices from the previous frame or identity. Enforce `parentIndex < index` when constructing the `Skeleton`.
- **Transforming normals by the raw upper 3x3 under squash-and-stretch:** Rigid rotations preserve orthogonality, but non-uniform bone scale skews lighting normals unless you use `transpose(inverse(upper3x3))`.

## How we test it

Compile and run the standalone Swift test suite:

```bash
swiftc -O -swift-version 5 SkeletalSkinning.swift main.swift -o /tmp/t_skinning && /tmp/t_skinning && rm -f /tmp/t_skinning
```

Regenerate the 2-panel visualization from the compiled Swift `--dump` output:

```bash
python3 -B render.py
```

The test harness runs 12 `check(...)` assertions covering: bind-pose palette identity (`world * invBind == I`), unchanged bind-pose vertex deformation, rigid 90-degree shoulder rotation, exact 50/50 split-weight midpoint deformation, unnormalized and zero-sum weight defense, non-uniform scale inverse-transpose normal orthogonality, clip crossfade endpoints (`t = 0`, `t = 1`), shortest-arc slerp across negative-dot quaternions, multi-joint FK hierarchy propagation, a 1M-vertex throughput benchmark, and bit-identical determinism. Note that `skinning.metal` is provided as a reference Metal shader and is not compile-checked.

## Try this

1. **Observe LBS candy-wrapper collapse:** Set `elbowDeg` to `150.0` in `dumpVisualData()`, re-run `python3 -B render.py`, and inspect how the sleeve pinches inward around the `50/50` elbow weight band compared to `75 deg`.
2. **Widen or tighten the elbow blend band:** Change the blend interval in `makeArmSleeveMesh()` from `[0.72, 1.28]` to `[0.95, 1.05]` (near-rigid) vs `[0.45, 1.55]` (wide rubbery hose), re-render `media/skinning.png`, and compare silhouette preservation.
3. **Add a 3-keyframe animated swing clip:** Expand `clipSwing` in `dumpVisualData()` with a wind-up keyframe at `t = 0.0`, apex at `t = 0.4`, and follow-through at `t = 1.0`, then sample `crossfadeClips` while both clips advance in time.
