# Decals and projected blobs

![Projected OBB target decal comparing raw wall streaking versus normal-angle fade alongside grounded blob shadows at three heights](media/decals.png)

*CPU reference: (1A) raw OBB decal streaking vertically up a perpendicular wall, (1B) normal-angle fade (`30-70 deg`) cutting cleanly at the wall corner, (2) analytic grounded blob shadow expanding and softening at heights `h = 0.0, 0.8, 1.8 m`. Render: [render.py](render.py).*

## What it is

An **oriented bounding box (OBB) decal projector** stamps surface details (scorch marks, tire tracks, blood splatters, target rings, puddles) onto arbitrary world geometry by transforming scene points into the decal's local `[-0.5, 0.5]^3` box, mapping `(local.x + 0.5, local.z + 0.5)` to texture UVs, and fading out steep surfaces via a normal-angle check. Paired with it, an **analytic grounded blob shadow** grounds jumping or hovering characters for a fraction of the cost of real-time shadow maps, dynamically softening and expanding as height above the floor increases.

## When to use / when not

Use OBB projected decals whenever marks must conform cleanly over uneven terrain, curbs, stairs, or modular walls without regenerating geometry meshes. Use analytic blob shadows under characters, pickups, and projectiles in mobile action games, platformers, and top-down arenas: players read jump height immediately from shadow width and darkness, and a single quad costs a tiny fraction of a shadow-map render pass. Do not use deferred depth-reconstructed decals if your renderer has no readable depth/normal buffer (use mesh-clipped forward decals instead), and do not rely on a flat blob shadow alone when accurate directional self-shadowing across complex vertical architecture is required.

## How it works

1. **OBB local-space projection.** Given a decal centered at `C` with orthonormal axes `(R, U, F)` and extents `S = (width, height, depth)`, transform any world point `P` into normalized box space:
   `local = (dot(P - C, R) / S.x, dot(P - C, U) / S.y, dot(P - C, F) / S.z)`.
   Reject any point with `|local.x| > 0.5`, `|local.y| > 0.5`, or `|local.z| > 0.5` (all 6 out-of-bounds faces rejected with `inside = false`, MEASURED). Surviving points map to `uv = (local.x + 0.5, local.z + 0.5)`, placing the OBB center at exact `(0.5, 0.5)` (MEASURED) and rotating cleanly with box yaw (`90 deg` yaw maps world `+X` to `UV(0.50, 0.75)` and `-Z` to `UV(0.75, 0.50)`, MEASURED).
2. **Normal-angle fade prevents wall streaking.** Projecting along `-U` causes any wall parallel to the projection rays (`dot(surfN, U) = 0`) to sample the same `(local.x, local.z)` texel column all the way up the wall, producing stretched vertical stripes (Panel 1A). Multiplying opacity by `smoothstep(cos(maxAngle), cos(fullAngle), dot(surfN, U))` with `fullAngle = 30 deg` and `maxAngle = 70 deg` keeps flat floors at `1.000`, fades a `45 deg` slope smoothly to `0.780`, and eliminates both perpendicular walls (`0.000`) and back-facing ceilings (`0.000`, MEASURED).
3. **Height-aware analytic blob shadow.** Given caster height `h` above the floor (`0 <= h < maxShadowHeight`), expand radius linearly `r(h) = baseRadius + spread * h` and attenuate peak opacity by `(1 - h / maxShadowHeight)^1.35`. Inside the disk (`u = dist / r < 1`), multiply a smooth Gaussian `exp(-3.2 * u^2)` by a boundary window `1 - smoothstep(0.68, 1.0, u)` so opacity reaches exact `0.0` at `u = 1` with no visible quad border (MEASURED). Raising the caster from `0.0 m` to `1.8 m` widens radius from `0.48 m` to `0.98 m` while lowering peak opacity from `0.72` to `0.13` (MEASURED), and reaching `maxShadowHeight = 2.5 m` zeroes the shadow completely.
4. **Distance-scaled depth bias.** Forward-rendered decal or blob quads sitting flush at `y = groundY` z-fight as camera distance increases. Lifting the quad along the surface normal by `baseBias + distance * distanceScale` scales smoothly from `0.0054 m` up close to `0.0181 m` at distance (MEASURED). On CPU (Apple Silicon laptop class), 200,000 combined OBB decal + blob shadow evaluations finish in `6.97 ms` (MEASURED).

| Parameter / Metric | Value | Kind | Effect |
|---|---|---|---|
| `fullAngleDegrees` / `maxAngleDegrees` | `30 deg` / `70 deg` | GUESS | Normal-angle fade window eliminating wall streaks |
| `baseRadius` / `radiusSpreadPerMeter` | `0.48 m` / `0.28 m/m` | GUESS | Grounded blob size and expansion rate with jump height |
| `baseOpacity` / `maxShadowHeight` | `0.72` / `2.5 m` | GUESS | Peak grounded darkness and fade-out ceiling |
| `baseDepthBias` / `distanceBiasScale` | `0.004 m` / `0.0005` | GUESS | Surface lift preventing z-fighting across depth range |
| Angle fade (`0 deg / 45 deg / 90 deg`) | `1.000` / `0.780` / `0.000` | MEASURED | Clean transition across slopes and crisp wall cut-off |
| Blob shadow (`h = 0.0 / 0.8 / 1.8 m`) | `r = 0.48 / 0.70 / 0.98 m`, `op = 0.72 / 0.44 / 0.13` | MEASURED | Instant visual depth cue for airborne characters |
| 200k CPU decal + blob evals (Apple Silicon laptop class) | `6.97 ms` | MEASURED | Lightweight math suitable for both CPU culling and GPU shaders |

## Code walk-through

From [DecalsAndBlobs.swift](DecalsAndBlobs.swift):

```swift
public func evaluateDecal(
    worldPos: SIMD3<Float>, surfaceNormal: SIMD3<Float>, decal: DecalBox, enableAngleFade: Bool = true
) -> DecalSample {
    let delta = worldPos - decal.center
    let lx = simd_dot(delta, decal.right) / decal.size.x
    let ly = simd_dot(delta, decal.up) / decal.size.y
    let lz = simd_dot(delta, decal.forward) / decal.size.z
    if abs(lx) > 0.5 || abs(ly) > 0.5 || abs(lz) > 0.5 {
        return DecalSample(inside: false, localPos: SIMD3(lx, ly, lz), uv: .zero, angleAlpha: 0, depthAlpha: 0, alpha: 0)
    }
    let uv = SIMD2<Float>(lx + 0.5, lz + 0.5)
    let align = simd_dot(simd_normalize(surfaceNormal), decal.up)
    let angleAlpha = enableAngleFade ? smoothstep(decal.cosMaxAngle, decal.cosFullAngle, align) : 1.0
    let depthAlpha = decal.depthEdgeFade > 1e-5 ? (1.0 - smoothstep(0.5 - decal.depthEdgeFade, 0.5, abs(ly))) : 1.0
    return DecalSample(inside: true, localPos: SIMD3(lx, ly, lz), uv: uv, angleAlpha: angleAlpha, depthAlpha: depthAlpha, alpha: angleAlpha * depthAlpha)
}

public func evaluateBlobShadow(
    groundXZ: SIMD2<Float>, casterXZ: SIMD2<Float>, casterHeightAboveGround: Float, config: BlobShadowConfig
) -> BlobShadowSample {
    if casterHeightAboveGround < -0.05 || casterHeightAboveGround >= config.maxShadowHeight {
        return BlobShadowSample(opacity: 0, radius: config.baseRadius, heightFactor: 0)
    }
    let h = max(0.0, casterHeightAboveGround)
    let radius = config.baseRadius + config.radiusSpreadPerMeter * h
    let heightFactor = pow(max(0.0, 1.0 - h / config.maxShadowHeight), 1.35)
    let u = simd_length(groundXZ - casterXZ) / radius
    if u >= 1.0 { return BlobShadowSample(opacity: 0, radius: radius, heightFactor: heightFactor) }
    let opacity = config.baseOpacity * heightFactor * exp(-config.gaussianSharpness * u * u) * (1.0 - smoothstep(0.68, 1.0, u))
    return BlobShadowSample(opacity: opacity, radius: radius, heightFactor: heightFactor)
}
```

`evaluateDecal` turns an OBB test into three dot products and a single `smoothstep` on `dot(surfN, decal.up)`. `evaluateBlobShadow` pairs an exponential Gaussian falloff with a smooth edge window so the shadow never clips against its bounding quad.

[decal.metal](decal.metal) provides both the deferred depth/normal-reconstructed OBB decal fragment shader and the forward-rendered ground blob shadow vertex/fragment pass. Note that `decal.metal` is **not compile-checked** (the Metal toolchain was not installed where this was written).

## Pitfalls

1. **Omitting normal-angle fade on floor decals near walls.** Any OBB intersecting a wall or curb stretches the last texel row vertically across the entire wall height. Always fade by `dot(surfaceNormal, projectorUp)`.
2. **Culling deferred decal boxes with back-face culling when the camera walks inside the box.** If the camera enters a decal's OBB, front faces are clipped by the near plane and the decal vanishes. Render deferred decal volumes with front-face culling (draw back faces) and inverted depth testing (`greaterEqual`) whenever the camera can approach the volume.
3. **Hard rectangular border on blob shadow quads.** A pure Gaussian `exp(-3 * u^2)` is still `0.05` at `u = 1.0`, leaving a faint visible square around the shadow on bright floors. Multiply by a smooth window reaching exact `0.0` at `u = 1.0`.
4. **Constant depth bias causing z-fighting at mid-range or floating shadows up close.** A tiny bias flickers 25 m away in perspective depth buffers; a huge bias detaches the shadow from a character's shoes. Use a small base offset plus a distance-proportional term (or Metal `setDepthBias` slope-scaled bias).
5. **Projecting decals onto moving characters standing inside the OBB.** A scorch mark on the floor will stamp onto a player's legs unless dynamic characters write a stencil bit (or exclude themselves from the decal pass).

## How we test it

```sh
swiftc -O -swift-version 5 DecalsAndBlobs.swift main.swift -o /tmp/t_dec && /tmp/t_dec && rm -f /tmp/t_dec
```

12 checks verify: center point mapping to exact UV `(0.5, 0.5)`, rejection of points outside all 6 OBB faces, accurate UV rotation under 90-degree yaw, full `1.0` alpha on flat floors, `0.0` alpha on perpendicular walls with angle fade vs `1.0` raw, intermediate `0.780` fade on a 45-degree slope, `0.0` alpha on back-facing ceilings, peak grounded blob shadow at `h = 0`, monotonic radius growth and opacity drop across `0.0 -> 1.8 m`, zero shadow at/above `maxShadowHeight`, exact `0.0` opacity at `r = radius`, and distance-scaled depth bias plus determinism. Expected last line: `all checks PASS`. Render comparison panels with `python3 -B render.py`.

## Try this

1. Widen `maxAngleDegrees` from `70` to `88` in [DecalsAndBlobs.swift](DecalsAndBlobs.swift) and test how close to vertical a steep rock face can get before the decal fades out.
2. Add a second rotated OBB decal in [render.py](render.py) overlapping the first at `45 deg` yaw to see how two projected decals composite cleanly across the same floor corner.
3. Change `gaussianSharpness` from `3.2` to `1.2` and `6.0` in `BlobShadowConfig` to compare a soft overcast ambient occlusion puddle against a crisp high-noon contact shadow.
