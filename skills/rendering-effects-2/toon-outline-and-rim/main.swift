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

// 1. Hard toon step produces exact discrete levels {0.0, 0.5, 1.0} for 3 bands
do {
    var uniqueLevels = Set<Int>()
    var allExact = true
    for i in 0...100 {
        let ndotl = Float(i) / 100.0
        let v = quantizeToonDiffuse(ndotl: ndotl, bands: 3, softness: 0.0)
        let rounded = Int((v * 2.0).rounded())
        if abs(v - Float(rounded) * 0.5) > 1e-6 {
            allExact = false
        }
        uniqueLevels.insert(rounded)
    }
    check(allExact && uniqueLevels == Set([0, 1, 2]),
          "hard 3-band toon diffuse yields exact discrete levels {0.0, 0.5, 1.0}")
}

// 2. Soft toon step is monotonic and smooth across transitions
do {
    var monotonic = true
    var prev: Float = -1.0
    for i in 0...200 {
        let ndotl = Float(i) / 200.0
        let v = quantizeToonDiffuse(ndotl: ndotl, bands: 3, softness: 0.08)
        if v + 1e-6 < prev { monotonic = false }
        prev = v
    }
    let mid = quantizeToonDiffuse(ndotl: 1.0 / 3.0, bands: 3, softness: 0.08)
    check(monotonic && abs(mid - 0.25) < 1e-4,
          "soft 3-band toon diffuse is monotonic and hits 0.25 at first threshold (measured \(String(format: "%.4f", mid)))")
}

// 3. Fresnel rim is 0 facing camera and peaks at grazing N.V -> 0
do {
    let cfg = ToonConfig(rimPower: 3.0, rimThreshold: 0.45, rimSoftness: 0.14, rimLightGating: 0.75)
    let view = SIMD3<Float>(0, 0, 1)
    let light = simd_normalize(SIMD3<Float>(0.6, 0.5, 0.6))
    let rimFront = evaluateFresnelRim(normal: SIMD3<Float>(0, 0, 1), viewDir: view, lightDir: light, config: cfg)
    let rimGrazing = evaluateFresnelRim(normal: simd_normalize(SIMD3<Float>(0.99, 0.0, 0.14)), viewDir: view, lightDir: light, config: cfg)
    check(rimFront == 0.0 && rimGrazing > 0.9,
          "Fresnel rim is 0 facing camera (\(rimFront)) and peaks at grazing (\(String(format: "%.3f", rimGrazing)))")
}

// 4. Rim light gating suppresses rim on the dark back side
do {
    let cfg = ToonConfig(rimPower: 3.0, rimThreshold: 0.45, rimSoftness: 0.14, rimLightGating: 0.85)
    let view = SIMD3<Float>(0, 0, 1)
    let light = SIMD3<Float>(1, 0, 0)
    let litGrazing = evaluateFresnelRim(normal: simd_normalize(SIMD3<Float>(0.99, 0, 0.14)), viewDir: view, lightDir: light, config: cfg)
    let darkGrazing = evaluateFresnelRim(normal: simd_normalize(SIMD3<Float>(-0.99, 0, 0.14)), viewDir: view, lightDir: light, config: cfg)
    check(litGrazing > 0.9 && darkGrazing < 0.20 && litGrazing > darkGrazing * 4.0,
          "light-gated rim highlights lit silhouette (\(String(format: "%.3f", litGrazing))) and suppresses dark side (\(String(format: "%.3f", darkGrazing)))")
}

// 5. Distance-scaled inverted-hull keeps projected screen thickness constant across 1x, 2x, 4x distances
do {
    let tanHalfFovY = tan(Float.pi / 6.0) // 60 deg vertical FOV
    let height: Float = 1080.0
    let targetPx: Float = 3.0
    let distances: [Float] = [4.0, 8.0, 16.0]
    var screenWidths: [Float] = []
    for d in distances {
        let pos = SIMD3<Float>(0, 0, -d)
        let ext = extrudeInvertedHullVertex(
            position: pos,
            smoothNormal: SIMD3<Float>(1, 0, 0),
            cameraPosition: .zero,
            tanHalfFovY: tanHalfFovY,
            viewportHeight: height,
            targetPixels: targetPx
        )
        let worldW = simd_length(ext - pos)
        screenWidths.append(projectedScreenPixels(worldWidth: worldW, distance: d, tanHalfFovY: tanHalfFovY, viewportHeight: height))
    }
    let maxErr = screenWidths.map { abs($0 - targetPx) }.max() ?? 1.0
    check(maxErr < 1e-4,
          "distance-scaled hull stays constant at 3.00 px across 4m/8m/16m (max err \(String(format: "%.6f", maxErr)) px)")
}

// 6. Clamping prevents collapse up close and runaway bloat far away
do {
    let tanHalfFovY = tan(Float.pi / 6.0)
    let nearW = distanceScaledHullWidth(distance: 0.01, tanHalfFovY: tanHalfFovY, viewportHeight: 1080, targetPixels: 3.0, minWorldWidth: 0.002, maxWorldWidth: 0.25)
    let farW = distanceScaledHullWidth(distance: 500.0, tanHalfFovY: tanHalfFovY, viewportHeight: 1080, targetPixels: 3.0, minWorldWidth: 0.002, maxWorldWidth: 0.25)
    check(abs(nearW - 0.002) < 1e-6 && abs(farW - 0.25) < 1e-6,
          "hull extrusion clamps safely near (\(nearW)m) and far (\(farW)m)")
}

// 7. Averaged smooth normals prevent cube-corner cracks vs flat face normals
do {
    let cube = makeHardEdgedUnitCube()
    let smooth = computeAveragedSmoothNormals(positions: cube.positions, indices: cube.indices)
    let extrudeW: Float = 0.05
    let targetCorner = SIMD3<Float>(0.5, 0.5, 0.5)
    var flatExtruded: [SIMD3<Float>] = []
    var smoothExtruded: [SIMD3<Float>] = []
    for i in 0..<cube.positions.count {
        if simd_length(cube.positions[i] - targetCorner) < 1e-5 {
            flatExtruded.append(cube.positions[i] + cube.flatNormals[i] * extrudeW)
            smoothExtruded.append(cube.positions[i] + smooth[i] * extrudeW)
        }
    }
    var flatMaxGap: Float = 0
    var smoothMaxGap: Float = 0
    for i in 0..<flatExtruded.count {
        for j in (i + 1)..<flatExtruded.count {
            flatMaxGap = max(flatMaxGap, simd_length(flatExtruded[i] - flatExtruded[j]))
            smoothMaxGap = max(smoothMaxGap, simd_length(smoothExtruded[i] - smoothExtruded[j]))
        }
    }
    check(flatExtruded.count == 3 && flatMaxGap > extrudeW * 1.35 && smoothMaxGap < 1e-6,
          "averaged smooth normals weld cube corner (gap \(String(format: "%.6f", smoothMaxGap))m vs flat crack \(String(format: "%.4f", flatMaxGap))m)")
}

// 8. Sobel returns 0 on a flat constant-depth, constant-normal plane
do {
    let gb = GBuffer(width: 16, height: 16, fillDepth: 5.0, fillNormal: SIMD3<Float>(0, 0, 1))
    let s = sobelEdge(gbuffer: gb, x: 8, y: 8)
    check(s.depthEdge < 1e-6 && s.normalEdge < 1e-6 && s.mask == 0.0,
          "Sobel returns zero edge on flat plane (depth \(s.depthEdge), normal \(s.normalEdge))")
}

// 9. Sobel detects depth step discontinuity while staying 0 away from the step
do {
    var gb = GBuffer(width: 16, height: 16, fillDepth: 5.0, fillNormal: SIMD3<Float>(0, 0, 1))
    for y in 0..<16 {
        for x in 8..<16 {
            gb.depth[y * 16 + x] = 9.0
        }
    }
    let onEdge = sobelEdge(gbuffer: gb, x: 7, y: 8)
    let away = sobelEdge(gbuffer: gb, x: 3, y: 8)
    check(onEdge.depthEdge > 1.0 && onEdge.mask > 0.99 && away.mask == 0.0,
          "Sobel catches depth step (mag \(String(format: "%.2f", onEdge.depthEdge))) and ignores interior")
}

// 10. Sobel detects a 90-degree normal crease on a continuous constant-depth surface
do {
    var gb = GBuffer(width: 16, height: 16, fillDepth: 5.0, fillNormal: SIMD3<Float>(0, 0, 1))
    for y in 0..<16 {
        for x in 8..<16 {
            gb.normal[y * 16 + x] = SIMD3<Float>(1, 0, 0)
        }
    }
    let onCrease = sobelEdge(gbuffer: gb, x: 7, y: 8)
    check(onCrease.depthEdge < 1e-6 && onCrease.normalEdge > 4.0 && onCrease.mask > 0.99,
          "Sobel catches normal crease at constant depth (normal mag \(String(format: "%.2f", onCrease.normalEdge)))")
}

// 11. Shaded toon surface keeps lit side brighter than shadowed side and remains finite
do {
    let cfg = ToonConfig()
    let albedo = SIMD3<Float>(0.85, 0.35, 0.25)
    let view = SIMD3<Float>(0, 0, 1)
    let light = simd_normalize(SIMD3<Float>(0.5, 0.7, 0.5))
    let litColor = shadeToonSurface(albedo: albedo, normal: light, viewDir: view, lightDir: light, config: cfg)
    let darkNormal = simd_normalize(SIMD3<Float>(-0.55, -0.55, 0.63)) // visible to camera (N.V > 0.6) but in shadow (N.L < 0)
    let darkColor = shadeToonSurface(albedo: albedo, normal: darkNormal, viewDir: view, lightDir: light, config: cfg)
    let litLum = simd_dot(litColor, SIMD3<Float>(0.299, 0.587, 0.114))
    let darkLum = simd_dot(darkColor, SIMD3<Float>(0.299, 0.587, 0.114))
    check(litLum > darkLum * 2.5 && litColor.x.isFinite && darkColor.x.isFinite,
          "toon shader lit luminance (\(String(format: "%.3f", litLum))) exceeds shadow (\(String(format: "%.3f", darkLum)))")
}

// 12. Determinism check across repeated seeded runs
do {
    func runSeededTrial() -> SIMD3<Float> {
        var rng = SplitMix64(seed: 0xC0FFEE1234)
        let cfg = ToonConfig()
        var acc = SIMD3<Float>.zero
        for _ in 0..<500 {
            let n = simd_normalize(SIMD3<Float>(rng.nextFloat() * 2 - 1, rng.nextFloat() * 2 - 1, rng.nextFloat() + 0.1))
            let v = simd_normalize(SIMD3<Float>(rng.nextFloat() - 0.5, rng.nextFloat() - 0.5, 1.0))
            let l = simd_normalize(SIMD3<Float>(0.6, 0.7, 0.4))
            acc += shadeToonSurface(albedo: SIMD3<Float>(0.8, 0.5, 0.3), normal: n, viewDir: v, lightDir: l, config: cfg)
        }
        return acc
    }
    let a = runSeededTrial()
    let b = runSeededTrial()
    check(a == b, "seeded toon evaluation is bit-identical across repeated runs")
}

// Benchmark (Apple Silicon laptop class)
do {
    let w = 256, h = 256
    var gb = GBuffer(width: w, height: h, fillDepth: 6.0, fillNormal: SIMD3<Float>(0, 0, 1))
    for y in 40..<216 {
        for x in 40..<216 {
            let dx = Float(x - 128) / 80.0
            let dy = Float(y - 128) / 80.0
            let r2 = dx * dx + dy * dy
            if r2 < 1.0 {
                let z = sqrt(1.0 - r2)
                gb.depth[y * w + x] = 4.0 - z
                gb.normal[y * w + x] = SIMD3<Float>(dx, dy, z)
            }
        }
    }
    let t0 = DispatchTime.now().uptimeNanoseconds
    var edgePixels = 0
    for y in 0..<h {
        for x in 0..<w {
            if sobelEdge(gbuffer: gb, x: x, y: y).mask > 0.5 {
                edgePixels += 1
            }
        }
    }
    let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
    print(String(format: "BENCH(Apple Silicon laptop class): 256x256 Sobel edge pass = %.2f ms (%d edge px)", elapsedMs, edgePixels))
}

if failCount > 0 {
    print("FAILED \(failCount) checks")
    exit(1)
}
print("all checks PASS")
