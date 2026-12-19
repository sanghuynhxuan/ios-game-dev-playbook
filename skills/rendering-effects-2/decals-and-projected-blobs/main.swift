import Foundation
import simd

var passCount = 0
var failCount = 0

func check(_ condition: Bool, _ message: String) {
    if condition {
        passCount += 1
        print("PASS: \(message)")
    } else {
        failCount += 1
        print("FAIL: \(message)")
    }
}

let floorDecal = DecalBox.floorProjector(
    center: SIMD3<Float>(1.0, 0.0, -2.0),
    yawRadians: 0.0,
    size: SIMD3<Float>(2.0, 1.0, 2.0),
    fullAngleDegrees: 30.0,
    maxAngleDegrees: 70.0
)

// 1. Point at decal center maps to exact UV (0.5, 0.5)
do {
    let s = evaluateDecal(worldPos: floorDecal.center, surfaceNormal: SIMD3<Float>(0, 1, 0), decal: floorDecal)
    let err = simd_length(s.uv - SIMD2<Float>(0.5, 0.5))
    check(s.inside && err < 1e-6 && abs(s.alpha - 1.0) < 1e-6,
          "point at decal OBB center maps to UV (0.5, 0.5) with alpha 1.0")
}

// 2. Points outside OBB bounds along +/-X, +/-Y, +/-Z are all rejected
do {
    let outsideOffsets: [SIMD3<Float>] = [
        SIMD3<Float>( 1.05,  0.00,  0.00),
        SIMD3<Float>(-1.05,  0.00,  0.00),
        SIMD3<Float>( 0.00,  0.55,  0.00),
        SIMD3<Float>( 0.00, -0.55,  0.00),
        SIMD3<Float>( 0.00,  0.00,  1.05),
        SIMD3<Float>( 0.00,  0.00, -1.05),
    ]
    var allRejected = true
    for off in outsideOffsets {
        let s = evaluateDecal(worldPos: floorDecal.center + off, surfaceNormal: SIMD3<Float>(0, 1, 0), decal: floorDecal)
        if s.inside || s.alpha != 0.0 { allRejected = false }
    }
    check(allRejected, "all 6 out-of-bounds OBB face tests rejected with inside=false, alpha=0")
}

// 3. Rotated OBB (90 deg yaw) rotates projected UVs accurately
do {
    let rotDecal = DecalBox.floorProjector(
        center: .zero,
        yawRadians: Float.pi * 0.5, // right = (0, 0, -1), forward = (1, 0, 0)
        size: SIMD3<Float>(2.0, 1.0, 2.0)
    )
    // World +X (+0.5m) lies along rotated forward (+0.25 local Z -> v = 0.75, u = 0.5)
    let sX = evaluateDecal(worldPos: SIMD3<Float>(0.5, 0, 0), surfaceNormal: SIMD3<Float>(0, 1, 0), decal: rotDecal)
    // World -Z (-0.5m) lies along rotated right (+0.25 local X -> u = 0.75, v = 0.5)
    let sZ = evaluateDecal(worldPos: SIMD3<Float>(0, 0, -0.5), surfaceNormal: SIMD3<Float>(0, 1, 0), decal: rotDecal)
    let errX = simd_length(sX.uv - SIMD2<Float>(0.5, 0.75))
    let errZ = simd_length(sZ.uv - SIMD2<Float>(0.75, 0.5))
    check(sX.inside && sZ.inside && errX < 1e-5 && errZ < 1e-5,
          "90-deg rotated OBB maps world +X -> UV(0.50, 0.75) and -Z -> UV(0.75, 0.50)")
}

// 4. Flat floor matching projection axis gets alpha = 1.0
do {
    let s = evaluateDecal(worldPos: floorDecal.center + SIMD3<Float>(0.4, 0, -0.3), surfaceNormal: SIMD3<Float>(0, 1, 0), decal: floorDecal)
    check(s.inside && abs(s.angleAlpha - 1.0) < 1e-6,
          "flat floor aligned with projection axis gets full angleAlpha = 1.0")
}

// 5. Perpendicular wall gets alpha = 0.0 with angle fade enabled vs 1.0 disabled
do {
    let p = floorDecal.center + SIMD3<Float>(0.4, 0.2, 0.0)
    let wallN = SIMD3<Float>(1, 0, 0)
    let faded = evaluateDecal(worldPos: p, surfaceNormal: wallN, decal: floorDecal, enableAngleFade: true)
    let raw = evaluateDecal(worldPos: p, surfaceNormal: wallN, decal: floorDecal, enableAngleFade: false)
    check(faded.inside && faded.angleAlpha == 0.0 && raw.angleAlpha == 1.0,
          "perpendicular wall gets alpha=0.0 with angle fade vs 1.0 raw (eliminates streaking)")
}

// 6. 45-degree sloped surface receives intermediate fade between 0 and 1
do {
    let slopeN = simd_normalize(SIMD3<Float>(1, 1, 0)) // 45 deg -> cos = 0.7071 inside [cos70=0.342, cos30=0.866]
    let s = evaluateDecal(worldPos: floorDecal.center, surfaceNormal: slopeN, decal: floorDecal)
    check(s.inside && s.angleAlpha > 0.25 && s.angleAlpha < 0.90,
          "45-deg slope produces intermediate angle fade (alpha = \(String(format: "%.3f", s.angleAlpha)))")
}

// 7. Back-facing surface (dot < 0) receives zero alpha
do {
    let s = evaluateDecal(worldPos: floorDecal.center, surfaceNormal: SIMD3<Float>(0, -1, 0), decal: floorDecal)
    check(s.inside && s.angleAlpha == 0.0,
          "back-facing ceiling inside projector box receives alpha = 0.0")
}

// 8. Blob shadow at height = 0 is darkest and tightest
do {
    let cfg = BlobShadowConfig(baseRadius: 0.48, radiusSpreadPerMeter: 0.28, baseOpacity: 0.72, maxShadowHeight: 2.5)
    let s0 = evaluateBlobShadow(groundXZ: .zero, casterXZ: .zero, casterHeightAboveGround: 0.0, config: cfg)
    check(abs(s0.opacity - cfg.baseOpacity) < 1e-5 && abs(s0.radius - cfg.baseRadius) < 1e-5,
          "grounded blob shadow (h=0m) has peak opacity \(String(format: "%.2f", s0.opacity)) and tight radius \(String(format: "%.2f", s0.radius))m")
}

// 9. Raising caster height strictly increases blob radius and lowers center opacity monotonically
do {
    let cfg = BlobShadowConfig(baseRadius: 0.48, radiusSpreadPerMeter: 0.28, baseOpacity: 0.72, maxShadowHeight: 2.5)
    let heights: [Float] = [0.0, 0.5, 1.0, 1.8]
    let samples = heights.map { evaluateBlobShadow(groundXZ: .zero, casterXZ: .zero, casterHeightAboveGround: $0, config: cfg) }
    var radiusGrows = true
    var opacityDrops = true
    for i in 1..<samples.count {
        if samples[i].radius <= samples[i - 1].radius { radiusGrows = false }
        if samples[i].opacity >= samples[i - 1].opacity { opacityDrops = false }
    }
    check(radiusGrows && opacityDrops,
          "raising caster 0.0->1.8m widens radius (\(String(format: "%.2f", samples[0].radius))->\(String(format: "%.2f", samples[3].radius))m) and lowers opacity (\(String(format: "%.2f", samples[0].opacity))->\(String(format: "%.2f", samples[3].opacity)))")
}

// 10. Caster above maxShadowHeight casts zero blob shadow
do {
    let cfg = BlobShadowConfig(maxShadowHeight: 2.5)
    let atMax = evaluateBlobShadow(groundXZ: .zero, casterXZ: .zero, casterHeightAboveGround: 2.5, config: cfg)
    let above = evaluateBlobShadow(groundXZ: .zero, casterXZ: .zero, casterHeightAboveGround: 4.0, config: cfg)
    check(atMax.opacity == 0.0 && above.opacity == 0.0,
          "caster at/above maxShadowHeight (2.5m) casts zero blob shadow")
}

// 11. Blob shadow hits exact 0 at r >= radius (no visible hard quad border)
do {
    let cfg = BlobShadowConfig(baseRadius: 0.50, radiusSpreadPerMeter: 0.25, baseOpacity: 0.72, maxShadowHeight: 2.5)
    let h: Float = 0.8
    let center = evaluateBlobShadow(groundXZ: .zero, casterXZ: .zero, casterHeightAboveGround: h, config: cfg)
    let atEdge = evaluateBlobShadow(groundXZ: SIMD2<Float>(center.radius, 0), casterXZ: .zero, casterHeightAboveGround: h, config: cfg)
    let outside = evaluateBlobShadow(groundXZ: SIMD2<Float>(center.radius + 0.05, 0), casterXZ: .zero, casterHeightAboveGround: h, config: cfg)
    check(atEdge.opacity == 0.0 && outside.opacity == 0.0 && center.opacity > 0.3,
          "blob shadow tapers cleanly to exact 0.0 at r = radius (\(String(format: "%.2f", center.radius))m)")
}

// 12. Depth-offset bias scales with camera distance and evaluation is deterministic
do {
    let p = SIMD3<Float>(0, 0, 0)
    let n = SIMD3<Float>(0, 1, 0)
    let nearPos = depthBiasedSurfacePosition(surfacePos: p, surfaceNormal: n, cameraPos: SIMD3<Float>(0, 2, 2))
    let farPos = depthBiasedSurfacePosition(surfacePos: p, surfaceNormal: n, cameraPos: SIMD3<Float>(0, 20, 20))
    let nearLift = nearPos.y - p.y
    let farLift = farPos.y - p.y

    func runDeterminism() -> Float {
        var rng = SplitMix64(seed: 0xDEC41)
        var acc: Float = 0
        let cfg = BlobShadowConfig()
        for _ in 0..<400 {
            let wp = floorDecal.center + SIMD3<Float>(rng.nextFloat() * 2 - 1, rng.nextFloat() - 0.5, rng.nextFloat() * 2 - 1)
            let sn = simd_normalize(SIMD3<Float>(rng.nextFloat() - 0.5, rng.nextFloat(), rng.nextFloat() - 0.5))
            acc += evaluateDecal(worldPos: wp, surfaceNormal: sn, decal: floorDecal).alpha
            acc += evaluateBlobShadow(groundXZ: SIMD2<Float>(wp.x, wp.z), casterXZ: SIMD2<Float>(1, -2), casterHeightAboveGround: rng.nextFloat() * 2.0, config: cfg).opacity
        }
        return acc
    }
    let a = runDeterminism()
    let b = runDeterminism()
    check(nearLift > 0.004 && farLift > nearLift * 2.5 && a == b,
          "depth bias scales with distance (near \(String(format: "%.4f", nearLift))m -> far \(String(format: "%.4f", farLift))m) and evaluation is deterministic")
}

// Benchmark (Apple Silicon laptop class)
do {
    let n = 200_000
    let t0 = DispatchTime.now().uptimeNanoseconds
    var sum: Float = 0
    let cfg = BlobShadowConfig()
    for i in 0..<n {
        let fx = Float(i & 255) * 0.008 - 1.0
        let fz = Float((i >> 8) & 255) * 0.008 - 1.0
        let d = evaluateDecal(
            worldPos: floorDecal.center + SIMD3<Float>(fx, 0.0, fz),
            surfaceNormal: SIMD3<Float>(0, 1, 0),
            decal: floorDecal
        )
        let b = evaluateBlobShadow(groundXZ: SIMD2<Float>(fx, fz), casterXZ: .zero, casterHeightAboveGround: 0.6, config: cfg)
        sum += d.alpha + b.opacity
    }
    let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
    print(String(format: "BENCH(Apple Silicon laptop class): 200k OBB decal + blob shadow evals = %.2f ms (sum %.1f)", elapsedMs, sum))
}

if failCount > 0 {
    print("FAILED \(failCount) checks")
    exit(1)
}
print("all checks PASS")
