import Foundation
import simd

var passCount = 0
var failCount = 0

func check(_ condition: Bool, _ label: String) {
    if condition {
        passCount += 1
        print("[PASS] \(label)")
    } else {
        failCount += 1
        print("[FAIL] \(label)")
    }
}

/// Builds the showcase concave room corner + resting sphere + floating foreground sphere + corner block.
func makeShowcaseScene() -> [AnalyticPrimitive] {
    let wallMat = SIMD3<Float>(0.78, 0.80, 0.84)
    let floorMat = SIMD3<Float>(0.72, 0.74, 0.77)
    let sphereWarm = SIMD3<Float>(0.88, 0.62, 0.44)
    let sphereCool = SIMD3<Float>(0.46, 0.72, 0.88)
    let blockMat = SIMD3<Float>(0.68, 0.76, 0.66)

    return [
        // Floor (y = -1.2)
        .plane(point: SIMD3<Float>(0, -1.2, 0), normal: SIMD3<Float>(0, 1, 0), albedo: floorMat),
        // Back wall (z = -5.6)
        .plane(point: SIMD3<Float>(0, 0, -5.6), normal: SIMD3<Float>(0, 0, 1), albedo: wallMat),
        // Left wall angled slightly inward to show a crisp vertical 90-deg corner with back wall & floor
        .plane(point: SIMD3<Float>(-2.1, 0, 0), normal: SIMD3<Float>(1, 0, 0), albedo: wallMat * 0.95),
        // Large sphere resting directly on the floor near the corner (strong contact AO)
        .sphere(center: SIMD3<Float>(-0.55, -0.45, -4.35), radius: 0.75, albedo: sphereWarm),
        // Box sitting flush on floor against back wall (crisp 90-deg creases + convex front edges)
        .box(minCorner: SIMD3<Float>(0.55, -1.2, -5.58), maxCorner: SIMD3<Float>(1.65, -0.15, -4.45), albedo: blockMat),
        // Foreground sphere floating FAR in front of the back wall (z=-2.5 vs wall z=-5.6: proves zero halo!)
        .sphere(center: SIMD3<Float>(1.05, 0.48, -2.65), radius: 0.44, albedo: sphereCool),
    ]
}

func dumpJSON() {
    let w = 260
    let h = 170
    let cam = ViewCamera(width: w, height: h, fovYDegrees: 50.0)
    let gb = renderAnalyticGBuffer(camera: cam, primitives: makeShowcaseScene())
    let ssao = SSAOLite(config: SSAOConfig(
        sampleCount: 8,
        radius: 0.62,
        bias: 0.025,
        intensity: 1.55,
        enableRangeCheck: true,
        blurSpatialSigma: 1.65,
        blurDepthSigma: 0.22
    ))
    let rawAO = ssao.computeRawAO(gbuffer: gb)
    let blurAO = ssao.bilateralBlur5x5(rawAO: rawAO, gbuffer: gb)

    // Light direction in view space for Panel 4 composite
    let lightDir = simd_normalize(SIMD3<Float>(0.45, 0.72, 0.52))

    var depthBytes = [UInt8](repeating: 0, count: w * h * 3)
    var rawBytes = [UInt8](repeating: 0, count: w * h * 3)
    var blurBytes = [UInt8](repeating: 0, count: w * h * 3)
    var compBytes = [UInt8](repeating: 0, count: w * h * 3)

    let minD: Float = 2.0
    let maxD: Float = 6.8

    for i in 0..<(w * h) {
        let b3 = i * 3
        if !gb.valid[i] {
            depthBytes[b3] = 16; depthBytes[b3 + 1] = 20; depthBytes[b3 + 2] = 30
            rawBytes[b3] = 240; rawBytes[b3 + 1] = 244; rawBytes[b3 + 2] = 250
            blurBytes[b3] = 240; blurBytes[b3 + 1] = 244; blurBytes[b3 + 2] = 250
            compBytes[b3] = 20; compBytes[b3 + 1] = 26; compBytes[b3 + 2] = 38
            continue
        }

        // Panel 1: Depth-shaded geometry (near = bright cyan-white, far = deep slate) + subtle normal shading
        let dNorm = 1.0 - min(1.0, max(0.0, (gb.depth[i] - minD) / (maxD - minD)))
        let ndl = max(0.0, simd_dot(gb.normal[i], lightDir))
        let dShade = 0.20 + 0.80 * dNorm
        let dR = UInt8(min(255, max(0, Int((dShade * 0.72 + ndl * 0.14) * 255))))
        let dG = UInt8(min(255, max(0, Int((dShade * 0.88 + ndl * 0.10) * 255))))
        let dB = UInt8(min(255, max(0, Int((dShade * 1.00 + ndl * 0.05) * 255))))
        depthBytes[b3] = dR; depthBytes[b3 + 1] = dG; depthBytes[b3 + 2] = dB

        // Panel 2: Raw 8-tap SSAO
        let rVal = UInt8(min(255, max(0, Int(pow(rawAO[i], 0.85) * 255))))
        rawBytes[b3] = rVal; rawBytes[b3 + 1] = rVal; rawBytes[b3 + 2] = rVal

        // Panel 3: Bilateral blurred SSAO
        let bVal = UInt8(min(255, max(0, Int(pow(blurAO[i], 0.85) * 255))))
        blurBytes[b3] = bVal; blurBytes[b3 + 1] = bVal; blurBytes[b3 + 2] = bVal

        // Panel 4: Final lit + AO composite (ambient term modulated by blurAO, key light + hemisphere fill)
        let ao = blurAO[i]
        let ambient = SIMD3<Float>(0.34, 0.37, 0.44) * ao
        let diffuse = SIMD3<Float>(0.78, 0.75, 0.70) * (ndl * (0.35 + 0.65 * ao))
        let linear = gb.albedo[i] * (ambient + diffuse)
        let srgb = SIMD3<Float>(
            pow(min(1.0, max(0.0, linear.x)), 1.0 / 2.2),
            pow(min(1.0, max(0.0, linear.y)), 1.0 / 2.2),
            pow(min(1.0, max(0.0, linear.z)), 1.0 / 2.2)
        )
        compBytes[b3] = UInt8(srgb.x * 255.0 + 0.5)
        compBytes[b3 + 1] = UInt8(srgb.y * 255.0 + 0.5)
        compBytes[b3 + 2] = UInt8(srgb.z * 255.0 + 0.5)
    }

    print("{")
    print("  \"width\": \(w),")
    print("  \"height\": \(h),")
    print("  \"depth\": \"\(Data(depthBytes).base64EncodedString())\",")
    print("  \"raw_ao\": \"\(Data(rawBytes).base64EncodedString())\",")
    print("  \"blur_ao\": \"\(Data(blurBytes).base64EncodedString())\",")
    print("  \"composite\": \"\(Data(compBytes).base64EncodedString())\"")
    print("}")
}

func runTests() {
    // Check 1: All hemisphere kernel samples lie in z > 0 with length in (0, 1]
    do {
        let kernel = SSAOLite.buildHemisphereKernel(count: 16)
        let allValid = kernel.allSatisfy { v in
            let len = simd_length(v)
            return v.z > 0.0 && len > 0.0 && len <= 1.0 + 1e-5
        }
        check(allValid && kernel.count == 16, "all 16 hemisphere kernel samples have z > 0 and length in (0, 1]")
    }

    // Check 2: Quadratic clustering puts strictly more samples near origin than outer shell
    do {
        let kernel = SSAOLite.buildHemisphereKernel(count: 16)
        let inner = kernel.filter { simd_length($0) < 0.5 }.count
        let outer = kernel.count - inner
        check(
            inner > outer && inner >= 10,
            "quadratic clustering concentrates \(inner) samples in inner half-radius vs \(outer) in outer shell"
        )
    }

    // Check 3: 4x4 rotation tile vectors are unit-length in XY plane (z == 0)
    do {
        let tile = SSAOLite.buildRotationTile4x4(seed: 0x1234)
        let allUnitXY = tile.count == 16 && tile.allSatisfy {
            abs(simd_length($0) - 1.0) < 1e-5 && $0.z == 0.0
        }
        // Check angular diversity (mean vector near zero)
        let meanVec = tile.reduce(SIMD3<Float>.zero, +) / 16.0
        check(
            allUnitXY && simd_length(meanVec) < 1e-4,
            "4x4 rotation tile has 16 balanced unit XY vectors with zero net directional bias"
        )
    }

    // Check 4: Flat infinite plane yields AO == 1.0 with zero false darkening
    do {
        let cam = ViewCamera(width: 64, height: 64, fovYDegrees: 50.0)
        let gb = renderAnalyticGBuffer(camera: cam, primitives: [
            .plane(point: SIMD3<Float>(0, 0, -4.0), normal: SIMD3<Float>(0, 0, 1), albedo: SIMD3<Float>(0.8, 0.8, 0.8))
        ])
        let ssao = SSAOLite(config: SSAOConfig(sampleCount: 16, radius: 0.5, bias: 0.02, intensity: 1.5))
        let ao = ssao.computeRawAO(gbuffer: gb)
        var minAO: Float = 1.0
        for y in 12..<52 {
            for x in 12..<52 {
                minAO = min(minAO, ao[y * 64 + x])
            }
        }
        check(
            minAO >= 1.0 - 1e-4,
            String(format: "flat infinite plane yields AO == %.4f with zero false darkening", minAO)
        )
    }

    // Check 5: Concave 90-deg corner yields AO strictly < 0.7
    do {
        let cam = ViewCamera(width: 96, height: 96, fovYDegrees: 50.0)
        // Two perpendicular walls meeting at x = 0, z = -4.0 rotated 45 deg toward camera
        let nLeft = simd_normalize(SIMD3<Float>(1, 0, 1))
        let nRight = simd_normalize(SIMD3<Float>(-1, 0, 1))
        let gb = renderAnalyticGBuffer(camera: cam, primitives: [
            .plane(point: SIMD3<Float>(0, 0, -4.0), normal: nLeft, albedo: SIMD3<Float>(0.8, 0.8, 0.8)),
            .plane(point: SIMD3<Float>(0, 0, -4.0), normal: nRight, albedo: SIMD3<Float>(0.8, 0.8, 0.8)),
        ])
        let ssao = SSAOLite(config: SSAOConfig(sampleCount: 16, radius: 0.65, bias: 0.02, intensity: 1.6))
        let ao = ssao.computeRawAO(gbuffer: gb)
        let blurred = ssao.bilateralBlur5x5(rawAO: ao, gbuffer: gb)
        // Center column x = 48 sits directly inside the 90-deg concave crease
        let creaseAO = blurred[48 * 96 + 48]
        let farWallAO = blurred[48 * 96 + 12]
        check(
            creaseAO < 0.70 && farWallAO > creaseAO + 0.25,
            String(format: "concave 90-deg corner AO = %.3f (< 0.70) vs open wall AO = %.3f", creaseAO, farWallAO)
        )
    }

    // Check 6: Convex outer edge yields AO near 1.0
    do {
        let cam = ViewCamera(width: 96, height: 96, fovYDegrees: 50.0)
        let gb = renderAnalyticGBuffer(camera: cam, primitives: [
            .box(minCorner: SIMD3<Float>(-0.8, -0.8, -4.5), maxCorner: SIMD3<Float>(0.8, 0.8, -2.8), albedo: SIMD3<Float>(0.8, 0.8, 0.8))
        ])
        let ssao = SSAOLite(config: SSAOConfig(sampleCount: 16, radius: 0.5, bias: 0.02, intensity: 1.5))
        let ao = ssao.computeRawAO(gbuffer: gb)
        // Sample pixels on the front face right next to the convex outer silhouette edge
        var edgeSamples: [Float] = []
        for y in 36..<60 {
            for x in 10..<86 {
                let idx = y * 96 + x
                if gb.valid[idx] && (!gb.valid[idx - 1] || !gb.valid[idx + 1]) {
                    edgeSamples.append(ao[idx])
                }
            }
        }
        let avgEdgeAO = edgeSamples.reduce(0, +) / Float(max(1, edgeSamples.count))
        check(
            !edgeSamples.isEmpty && avgEdgeAO > 0.95,
            String(format: "convex outer box edge yields AO = %.4f (near 1.0, %d edge pixels)", avgEdgeAO, edgeSamples.count)
        )
    }

    // Check 7: Range check eliminates dark halo around foreground sphere against distant back wall
    do {
        let cam = ViewCamera(width: 96, height: 96, fovYDegrees: 50.0)
        // Sphere at z = -2.2, back wall far behind at z = -6.5 (depth jump = 4.3 >> radius 0.65)
        let gb = renderAnalyticGBuffer(camera: cam, primitives: [
            .plane(point: SIMD3<Float>(0, 0, -6.5), normal: SIMD3<Float>(0, 0, 1), albedo: SIMD3<Float>(0.8, 0.8, 0.8)),
            .sphere(center: SIMD3<Float>(0, 0, -2.2), radius: 0.45, albedo: SIMD3<Float>(0.7, 0.5, 0.4)),
        ])
        let ssaoOn = SSAOLite(config: SSAOConfig(sampleCount: 16, radius: 0.70, bias: 0.02, intensity: 1.8, enableRangeCheck: true))
        let ssaoOff = SSAOLite(config: SSAOConfig(sampleCount: 16, radius: 0.70, bias: 0.02, intensity: 1.8, enableRangeCheck: false))
        let aoOn = ssaoOn.computeRawAO(gbuffer: gb)
        let aoOff = ssaoOff.computeRawAO(gbuffer: gb)

        // Find background wall pixels immediately adjacent (within 2 px) to the foreground sphere silhouette
        var haloOn: [Float] = []
        var haloOff: [Float] = []
        for y in 20..<76 {
            for x in 20..<76 {
                let idx = y * 96 + x
                if gb.depth[idx] > 5.5 {
                    let nearSphere = gb.depth[idx - 1] < 3.0 || gb.depth[idx + 1] < 3.0 ||
                                     gb.depth[idx - 96] < 3.0 || gb.depth[idx + 96] < 3.0
                    if nearSphere {
                        haloOn.append(aoOn[idx])
                        haloOff.append(aoOff[idx])
                    }
                }
            }
        }
        let minOn = haloOn.min() ?? 0
        let minOff = haloOff.min() ?? 1
        check(
            !haloOn.isEmpty && minOn > 0.92 && minOff < 0.65,
            String(format: "range check eliminates foreground halo: ON minAO=%.3f vs OFF dark halo=%.3f", minOn, minOff)
        )
    }

    // Check 8: 5x5 bilateral blur reduces flat-surface noise variance significantly
    do {
        let cam = ViewCamera(width: 48, height: 48, fovYDegrees: 50.0)
        let gb = renderAnalyticGBuffer(camera: cam, primitives: [
            .plane(point: SIMD3<Float>(0, 0, -4.0), normal: SIMD3<Float>(0, 0, 1), albedo: SIMD3<Float>(0.8, 0.8, 0.8))
        ])
        // Synthesize checkerboard/high-frequency 4x4 noise over flat depth buffer
        var noisy = [Float](repeating: 0.75, count: 48 * 48)
        for y in 0..<48 {
            for x in 0..<48 {
                let jitter: Float = ((x + y) & 1 == 0) ? 0.20 : -0.20
                noisy[y * 48 + x] = 0.70 + jitter
            }
        }
        let ssao = SSAOLite(config: SSAOConfig(blurSpatialSigma: 1.6, blurDepthSigma: 0.2))
        let blurred = ssao.bilateralBlur5x5(rawAO: noisy, gbuffer: gb)

        func variance(_ arr: [Float]) -> Float {
            var vals: [Float] = []
            for y in 6..<42 {
                for x in 6..<42 { vals.append(arr[y * 48 + x]) }
            }
            let mean = vals.reduce(0, +) / Float(vals.count)
            return vals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(vals.count)
        }
        let vBefore = variance(noisy)
        let vAfter = variance(blurred)
        let reduction = (1.0 - vAfter / vBefore) * 100.0
        check(
            vAfter < vBefore * 0.10,
            String(format: "5x5 bilateral blur cuts flat-surface noise variance by %.1f%% (%.4f -> %.6f)", reduction, vBefore, vAfter)
        )
    }

    // Check 9: 5x5 bilateral blur preserves a sharp depth step edge without bleeding dark AO across it
    do {
        let cam = ViewCamera(width: 48, height: 48, fovYDegrees: 50.0)
        var gb = GBuffer(camera: cam)
        var rawAO = [Float](repeating: 1.0, count: 48 * 48)
        for y in 0..<48 {
            for x in 0..<48 {
                let idx = y * 48 + x
                gb.valid[idx] = true
                gb.normal[idx] = SIMD3<Float>(0, 0, 1)
                if x < 24 {
                    // Foreground bright surface at z = -2.0
                    gb.depth[idx] = 2.0
                    gb.position[idx] = SIMD3<Float>(0, 0, -2.0)
                    rawAO[idx] = 1.0
                } else {
                    // Background dark occluded surface at z = -5.0 (depth step = 3.0)
                    gb.depth[idx] = 5.0
                    gb.position[idx] = SIMD3<Float>(0, 0, -5.0)
                    rawAO[idx] = 0.2
                }
            }
        }
        let ssao = SSAOLite(config: SSAOConfig(blurSpatialSigma: 1.8, blurDepthSigma: 0.20))
        let blurred = ssao.bilateralBlur5x5(rawAO: rawAO, gbuffer: gb)
        let fgEdge = blurred[24 * 48 + 23] // right next to depth step on foreground side
        let bgEdge = blurred[24 * 48 + 24] // right next to depth step on background side
        check(
            fgEdge > 0.999 && bgEdge < 0.201,
            String(format: "bilateral blur preserves depth step edge with zero bleed (fg=%.4f, bg=%.4f)", fgEdge, bgEdge)
        )
    }

    // Check 10: Larger sample radius expands occlusion darkening inside a concave corner
    do {
        let cam = ViewCamera(width: 80, height: 80, fovYDegrees: 50.0)
        let nLeft = simd_normalize(SIMD3<Float>(1, 0, 1))
        let nRight = simd_normalize(SIMD3<Float>(-1, 0, 1))
        let gb = renderAnalyticGBuffer(camera: cam, primitives: [
            .plane(point: SIMD3<Float>(0, 0, -4.0), normal: nLeft, albedo: SIMD3<Float>(0.8, 0.8, 0.8)),
            .plane(point: SIMD3<Float>(0, 0, -4.0), normal: nRight, albedo: SIMD3<Float>(0.8, 0.8, 0.8)),
        ])
        let smallR = SSAOLite(config: SSAOConfig(sampleCount: 16, radius: 0.25, bias: 0.02, intensity: 1.5))
        let largeR = SSAOLite(config: SSAOConfig(sampleCount: 16, radius: 0.90, bias: 0.02, intensity: 1.5))
        let aoS = smallR.computeRawAO(gbuffer: gb)
        let aoL = largeR.computeRawAO(gbuffer: gb)
        let occPixelsS = aoS.filter { $0 < 0.90 }.count
        let occPixelsL = aoL.filter { $0 < 0.90 }.count
        let meanS = aoS.reduce(0, +) / Float(aoS.count)
        let meanL = aoL.reduce(0, +) / Float(aoL.count)
        check(
            occPixelsL > occPixelsS * 2 && meanL < meanS - 0.02,
            String(format: "larger radius expands corner occlusion (r=0.25: %d px, mean=%.3f vs r=0.90: %d px, mean=%.3f)",
                   occPixelsS, meanS, occPixelsL, meanL)
        )
    }

    // Check 11: Sphere resting on floor exhibits stronger contact darkening at base than top pole
    do {
        let cam = ViewCamera(width: 120, height: 90, fovYDegrees: 50.0)
        let gb = renderAnalyticGBuffer(camera: cam, primitives: [
            .plane(point: SIMD3<Float>(0, -1.0, 0), normal: SIMD3<Float>(0, 1, 0), albedo: SIMD3<Float>(0.8, 0.8, 0.8)),
            .sphere(center: SIMD3<Float>(0, -0.35, -3.6), radius: 0.65, albedo: SIMD3<Float>(0.8, 0.6, 0.5)),
        ])
        let ssao = SSAOLite(config: SSAOConfig(sampleCount: 16, radius: 0.55, bias: 0.02, intensity: 1.6))
        let blurred = ssao.bilateralBlur5x5(rawAO: ssao.computeRawAO(gbuffer: gb), gbuffer: gb)
        // Project top pole and floor pixel just beside contact base
        let topProj = cam.project(SIMD3<Float>(0, 0.28, -3.55))!
        let baseProj = cam.project(SIMD3<Float>(0.22, -0.99, -3.35))!
        let topAO = blurred[Int(topProj.y) * 120 + Int(topProj.x)]
        let baseAO = blurred[Int(baseProj.y) * 120 + Int(baseProj.x)]
        check(
            baseAO < 0.72 && topAO > 0.95 && baseAO < topAO - 0.25,
            String(format: "sphere-floor contact seam AO=%.3f is much darker than exposed top pole AO=%.3f", baseAO, topAO)
        )
    }

    // Check 12: Determinism across independent runs
    do {
        let cam = ViewCamera(width: 64, height: 48, fovYDegrees: 50.0)
        let gb = renderAnalyticGBuffer(camera: cam, primitives: makeShowcaseScene())
        let ssao1 = SSAOLite(config: SSAOConfig(sampleCount: 8, radius: 0.6, seed: 98765))
        let ssao2 = SSAOLite(config: SSAOConfig(sampleCount: 8, radius: 0.6, seed: 98765))
        let out1 = ssao1.bilateralBlur5x5(rawAO: ssao1.computeRawAO(gbuffer: gb), gbuffer: gb)
        let out2 = ssao2.bilateralBlur5x5(rawAO: ssao2.computeRawAO(gbuffer: gb), gbuffer: gb)
        check(out1 == out2, "determinism: SSAO + 5x5 bilateral blur produces bit-identical output")
    }

    // Benchmark: CPU half-res 160x120 8-tap SSAO + 5x5 bilateral blur (Apple Silicon laptop class)
    do {
        let cam = ViewCamera(width: 160, height: 120, fovYDegrees: 50.0)
        let gb = renderAnalyticGBuffer(camera: cam, primitives: makeShowcaseScene())
        let ssao = SSAOLite(config: SSAOConfig(sampleCount: 8, radius: 0.60, bias: 0.025, intensity: 1.5))

        let iters = 20
        let t0 = Date()
        var lastRaw: [Float] = []
        for _ in 0..<iters {
            lastRaw = ssao.computeRawAO(gbuffer: gb)
        }
        let rawMs = (Date().timeIntervalSince(t0) * 1000.0) / Double(iters)

        let t1 = Date()
        var lastBlur: [Float] = []
        for _ in 0..<iters {
            lastBlur = ssao.bilateralBlur5x5(rawAO: lastRaw, gbuffer: gb)
        }
        let blurMs = (Date().timeIntervalSince(t1) * 1000.0) / Double(iters)
        let avgAO = lastBlur.reduce(0, +) / Float(lastBlur.count)
        print(String(format: "[BENCH] 160x120 8-tap SSAO: raw=%.2f ms, 5x5 bilateral=%.2f ms, total=%.2f ms (avgAO=%.3f)",
                     rawMs, blurMs, rawMs + blurMs, avgAO))
    }

    if failCount > 0 {
        print("\(failCount) check(s) FAILED")
        exit(1)
    }
    print("\(passCount)/\(passCount) checks passed - all checks PASS")
}

if CommandLine.arguments.contains("--dump") {
    dumpJSON()
} else {
    runTests()
}
