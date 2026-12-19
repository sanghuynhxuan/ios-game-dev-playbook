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

func luminance(_ c: SIMD3<Float>) -> Float {
    0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
}

func dumpJSON() {
    // Render 3 compact analytic sky + layered mountain ridge scenes (Noon, Golden Sunset, Twilight/Night)
    // directly using SkyAndFog.swift, plus fog factor curves across distance.
    let imgW = 360
    let imgH = 190

    struct ScenePreset {
        let name: String
        let elevation: Float
        let azimuth: Float
        let ridgeAlbedo: SIMD3<Float>
        let sunLight: SIMD3<Float>
        let ambientLight: SIMD3<Float>
        let fogDensity: Float
        let fogFalloff: Float
    }

    let presets: [ScenePreset] = [
        ScenePreset(
            name: "noon",
            elevation: 54.0,
            azimuth: 18.0,
            ridgeAlbedo: SIMD3<Float>(0.10, 0.16, 0.12),
            sunLight: SIMD3<Float>(1.0, 0.96, 0.88),
            ambientLight: SIMD3<Float>(0.14, 0.22, 0.34),
            fogDensity: 0.0115,
            fogFalloff: 0.055
        ),
        ScenePreset(
            name: "sunset",
            elevation: 8.5,
            azimuth: -18.0,
            ridgeAlbedo: SIMD3<Float>(0.12, 0.10, 0.11),
            sunLight: SIMD3<Float>(1.0, 0.45, 0.16),
            ambientLight: SIMD3<Float>(0.14, 0.09, 0.15),
            fogDensity: 0.0145,
            fogFalloff: 0.050
        ),
        ScenePreset(
            name: "night",
            elevation: -14.0,
            azimuth: -20.0,
            ridgeAlbedo: SIMD3<Float>(0.04, 0.06, 0.10),
            sunLight: SIMD3<Float>(0.15, 0.22, 0.35),
            ambientLight: SIMD3<Float>(0.03, 0.05, 0.10),
            fogDensity: 0.0125,
            fogFalloff: 0.048
        ),
    ]

    // Deterministic ridge height profile at layer index `k` and horizontal angle `xNorm in [-1, 1]`.
    func ridgeHeight(layer: Int, xNorm: Float) -> Float {
        let f = Float(layer)
        let h1 = sin(xNorm * (3.1 + f * 0.7) + f * 1.9) * 0.55
        let h2 = cos(xNorm * (7.3 + f * 1.2) - f * 2.4) * 0.25
        let h3 = sin(xNorm * (15.0 + f * 2.1) + f * 0.8) * 0.10
        let peakBoost = exp(-pow(xNorm - (f - 2.0) * 0.22, 2.0) * 6.0) * 0.45
        return max(0.05, 0.42 + 0.28 * (h1 + h2 + h3) + peakBoost)
    }

    let layers: [(dist: Float, maxAlt: Float)] = [
        (240.0, 44.0),
        (165.0, 34.0),
        (105.0, 24.0),
        (58.0, 15.0),
        (26.0, 7.5),
    ]

    let cameraPos = SIMD3<Float>(0, 4.0, 0)
    var renderedScenes: [String] = []

    for preset in presets {
        let model = SkyAndFog(sky: SkyConfig.fromSunAngles(elevationDegrees: preset.elevation, azimuthDegrees: preset.azimuth))
        let fogMode = FogMode.exponentialHeight(baseDensity: preset.fogDensity, heightFalloff: preset.fogFalloff, baseHeight: 0.0)
        var rgbBytes: [UInt8] = []
        rgbBytes.reserveCapacity(imgW * imgH * 3)

        // Precompute ridge screen heights and slopes per column for crisp silhouette + subtle lighting.
        for py in 0..<imgH {
            let vNorm = 1.0 - Float(py) / Float(imgH - 1) // 0 bottom .. 1 top
            let pitch = (vNorm - 0.22) * 0.88 // horizon near vNorm = 0.22
            for px in 0..<imgW {
                let uNorm = (Float(px) / Float(imgW - 1)) * 2.0 - 1.0
                let yaw = uNorm * 0.75
                let viewDir = simd_normalize(SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch)))

                var color = model.evaluateSky(viewDirection: viewDir, includeSunDisc: true)

                // Subtle procedural stars at night
                if preset.elevation < -5.0 && viewDir.y > 0.08 {
                    let h = sin(Float(px) * 12.9898 + Float(py) * 78.233) * 43758.5453
                    let frac = h - floor(h)
                    if frac > 0.9965 {
                        let twinkle = (frac - 0.9965) / 0.0035
                        color += SIMD3<Float>(0.75, 0.82, 1.0) * (twinkle * 0.65 * SkyAndFog.smoothstep(0.08, 0.35, viewDir.y))
                    }
                }

                // Draw mountain layers back-to-front (farther layers painted first, nearer overwrite)
                for (idx, layer) in layers.enumerated() {
                    let hFrac = ridgeHeight(layer: idx, xNorm: uNorm)
                    let ridgeTopAlt = hFrac * layer.maxAlt
                    // Altitude of this pixel's ray at layer.dist
                    let rayAlt = cameraPos.y + (viewDir.y / max(0.2, -viewDir.z)) * layer.dist
                    if rayAlt <= ridgeTopAlt {
                        // Approximate ridge slope for directional rim/diffuse shading
                        let hNext = ridgeHeight(layer: idx, xNorm: uNorm + 0.015)
                        let slope = (hNext - hFrac) * 18.0
                        let normal = simd_normalize(SIMD3<Float>(-slope, 0.85, 0.52))
                        let ndl = max(0.0, simd_dot(normal, model.sky.sunDirection))
                        // Subtle valley-to-peak albedo gradient
                        let altFrac = SkyAndFog.clamp01(rayAlt / max(ridgeTopAlt, 0.1))
                        let albedo = preset.ridgeAlbedo * (0.65 + 0.55 * altFrac)
                        let lit = albedo * (preset.ambientLight + preset.sunLight * (ndl * 0.85))
                        let hitPos = SIMD3<Float>(viewDir.x * layer.dist, max(0.0, rayAlt), viewDir.z * layer.dist)
                        let (fogged, _) = model.applyFog(surfaceColor: lit, cameraPos: cameraPos, targetPos: hitPos, mode: fogMode)
                        color = fogged
                    }
                }

                let srgb = SkyAndFog.tonemapSRGB(color)
                rgbBytes.append(UInt8(min(255, max(0, Int(srgb.x * 255.0 + 0.5)))))
                rgbBytes.append(UInt8(min(255, max(0, Int(srgb.y * 255.0 + 0.5)))))
                rgbBytes.append(UInt8(min(255, max(0, Int(srgb.z * 255.0 + 0.5)))))
            }
        }
        let b64 = Data(rgbBytes).base64EncodedString()
        renderedScenes.append("    \"\(preset.name)\": \"\(b64)\"")
    }

    // Fog factor vs distance curves across all 4 modes
    let model = SkyAndFog()
    let distSteps = 61
    var dists: [Float] = []
    var linVals: [Float] = []
    var expVals: [Float] = []
    var exp2Vals: [Float] = []
    var hValleyVals: [Float] = []
    var hPeakVals: [Float] = []

    let mLinear = FogMode.linear(start: 30.0, end: 220.0)
    let mExp = FogMode.exponential(density: 0.012)
    let mExp2 = FogMode.exponentialSquared(density: 0.010)
    let mHeight = FogMode.exponentialHeight(baseDensity: 0.022, heightFalloff: 0.06, baseHeight: 0.0)

    for i in 0..<distSteps {
        let d = Float(i) * 4.0 // 0 .. 240 m
        dists.append(d)
        linVals.append(model.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -d), mode: mLinear))
        expVals.append(model.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -d), mode: mExp))
        exp2Vals.append(model.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -d), mode: mExp2))
        hValleyVals.append(model.fogFactor(cameraPos: SIMD3<Float>(0, 2, 0), targetPos: SIMD3<Float>(0, 2, -d), mode: mHeight))
        hPeakVals.append(model.fogFactor(cameraPos: SIMD3<Float>(0, 35, 0), targetPos: SIMD3<Float>(0, 35, -d), mode: mHeight))
    }

    func arr(_ v: [Float]) -> String { "[" + v.map { String(format: "%.4f", $0) }.joined(separator: ",") + "]" }

    print("{")
    print("  \"width\": \(imgW),")
    print("  \"height\": \(imgH),")
    print("  \"scenes\": {")
    print(renderedScenes.joined(separator: ",\n"))
    print("  },")
    print("  \"curves\": {")
    print("    \"dist\": \(arr(dists)),")
    print("    \"linear\": \(arr(linVals)),")
    print("    \"exp\": \(arr(expVals)),")
    print("    \"exp2\": \(arr(exp2Vals)),")
    print("    \"height_valley\": \(arr(hValleyVals)),")
    print("    \"height_peak\": \(arr(hPeakVals))")
    print("  }")
    print("}")
}

func runTests() {
    // Check 1: Zenith is darker and bluer than horizon at noon
    do {
        let noon = SkyAndFog(sky: SkyConfig.fromSunAngles(elevationDegrees: 60.0, azimuthDegrees: 0.0))
        let zenith = noon.evaluateSky(viewDirection: SIMD3<Float>(0, 1, 0), includeSunDisc: false)
        let horizon = noon.evaluateSky(viewDirection: SIMD3<Float>(1, 0.02, 0), includeSunDisc: false)
        let zenithBlueRatio = zenith.z / max(zenith.x, 1e-4)
        let horizonBlueRatio = horizon.z / max(horizon.x, 1e-4)
        check(
            luminance(zenith) < luminance(horizon) && zenithBlueRatio > horizonBlueRatio,
            String(format: "noon zenith (lum=%.3f, B/R=%.2f) is darker & bluer than horizon (lum=%.3f, B/R=%.2f)",
                   luminance(zenith), zenithBlueRatio, luminance(horizon), horizonBlueRatio)
        )
    }

    // Check 2: Sun disc peaks sharply when viewDir aligns with sunDir
    do {
        let sky = SkyAndFog(sky: SkyConfig.fromSunAngles(elevationDegrees: 45.0, azimuthDegrees: 0.0))
        let s = sky.sky.sunDirection
        let onSun = sky.evaluateSky(viewDirection: s, includeSunDisc: true)
        let off10 = sky.evaluateSky(viewDirection: simd_normalize(s + SIMD3<Float>(0.18, 0, 0)), includeSunDisc: true)
        check(
            luminance(onSun) > luminance(off10) * 3.0,
            String(format: "sun disc peaks sharply at alignment (lum=%.2f vs 10-deg off=%.2f)", luminance(onSun), luminance(off10))
        )
    }

    // Check 3: Mie forward-scattering halo boosts radiance near sun vs opposite sky
    do {
        let sky = SkyAndFog(sky: SkyConfig.fromSunAngles(elevationDegrees: 35.0, azimuthDegrees: 0.0))
        let s = sky.sky.sunDirection
        let nearSun = sky.evaluateSky(viewDirection: simd_normalize(s + SIMD3<Float>(0.14, 0, 0)), includeSunDisc: false)
        let opposite = sky.evaluateSky(viewDirection: simd_normalize(SIMD3<Float>(-s.x, s.y, -s.z)), includeSunDisc: false)
        check(
            luminance(nearSun) > luminance(opposite) * 1.4,
            String(format: "Mie halo boosts near-sun radiance (lum=%.3f vs opposite=%.3f)", luminance(nearSun), luminance(opposite))
        )
    }

    // Check 4: Sunset lowers elevation and shifts horizon warm orange (R > B) vs noon
    do {
        let noon = SkyAndFog(sky: SkyConfig.fromSunAngles(elevationDegrees: 60.0, azimuthDegrees: 0.0))
        let sunset = SkyAndFog(sky: SkyConfig.fromSunAngles(elevationDegrees: 4.0, azimuthDegrees: 0.0))
        let viewHorizonTowardSun = simd_normalize(SIMD3<Float>(0, 0.03, -1))
        let noonH = noon.evaluateSky(viewDirection: viewHorizonTowardSun, includeSunDisc: false)
        let sunsetH = sunset.evaluateSky(viewDirection: viewHorizonTowardSun, includeSunDisc: false)
        check(
            sunsetH.x > sunsetH.z * 1.8 && noonH.z > noonH.x,
            String(format: "sunset horizon shifts warm orange (R=%.2f, B=%.2f) vs cool noon (R=%.2f, B=%.2f)",
                   sunsetH.x, sunsetH.z, noonH.x, noonH.z)
        )
    }

    // Check 5: Night elevation produces dark indigo zenith with zero NaN across hemisphere
    do {
        let night = SkyAndFog(sky: SkyConfig.fromSunAngles(elevationDegrees: -18.0, azimuthDegrees: 0.0))
        let zenith = night.evaluateSky(viewDirection: SIMD3<Float>(0, 1, 0), includeSunDisc: true)
        var allFinite = true
        for iy in 0...10 {
            for ix in -5...5 {
                let d = simd_normalize(SIMD3<Float>(Float(ix) * 0.2, Float(iy) * 0.1, -1.0))
                let c = night.evaluateSky(viewDirection: d, includeSunDisc: true)
                if !c.x.isFinite || !c.y.isFinite || !c.z.isFinite || c.x < 0 || c.y < 0 || c.z < 0 {
                    allFinite = false
                }
            }
        }
        check(
            allFinite && luminance(zenith) < 0.05 && zenith.z > zenith.x * 2.0,
            String(format: "night produces dark indigo zenith (lum=%.4f, B/R=%.2f) with zero NaN",
                   luminance(zenith), zenith.z / max(zenith.x, 1e-5))
        )
    }

    // Check 6: Linear fog equals 0 at start, 0.5 at midpoint, 1 at end
    do {
        let sf = SkyAndFog()
        let mode = FogMode.linear(start: 20.0, end: 120.0)
        let fBefore = sf.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -10), mode: mode)
        let fStart = sf.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -20), mode: mode)
        let fMid = sf.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -70), mode: mode)
        let fEnd = sf.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -120), mode: mode)
        let fPast = sf.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -200), mode: mode)
        check(
            fBefore == 0.0 && fStart == 0.0 && abs(fMid - 0.5) < 1e-5 && fEnd == 1.0 && fPast == 1.0,
            "linear fog exact: 0 before/at start, 0.5 at midpoint, 1 at/beyond end"
        )
    }

    // Check 7: Exp and Exp2 fog increase strictly monotonically in [0, 1) with distance
    do {
        let sf = SkyAndFog()
        let mExp = FogMode.exponential(density: 0.015)
        let mExp2 = FogMode.exponentialSquared(density: 0.012)
        var prevE: Float = -1
        var prevE2: Float = -1
        var ok = true
        for step in 0...25 {
            let d = Float(step) * 10.0
            let e = sf.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -d), mode: mExp)
            let e2 = sf.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -d), mode: mExp2)
            if !(e > prevE && e2 > prevE2 && e >= 0 && e < 1.0 && e2 >= 0 && e2 < 1.0) {
                ok = false
                break
            }
            prevE = e
            prevE2 = e2
        }
        check(ok, "exp and exp2 fog increase strictly monotonically in [0, 1) across 0..250 m")
    }

    // Check 8: Exp2 stays clearer than Exp at short range and overtakes at long range
    do {
        let sf = SkyAndFog()
        let density: Float = 0.02
        let mExp = FogMode.exponential(density: density)
        let mExp2 = FogMode.exponentialSquared(density: density)
        let shortExp = sf.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -20), mode: mExp)
        let shortExp2 = sf.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -20), mode: mExp2)
        let farExp = sf.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -100), mode: mExp)
        let farExp2 = sf.fogFactor(cameraPos: .zero, targetPos: SIMD3<Float>(0, 0, -100), mode: mExp2)
        check(
            shortExp2 < shortExp && farExp2 > farExp,
            String(format: "exp2 clearer short (%.3f < %.3f) and thicker far (%.3f > %.3f)",
                   shortExp2, shortExp, farExp2, farExp)
        )
    }

    // Check 9: Exponential height fog decreases monotonically with altitude (valley foggy, peak clear)
    do {
        let sf = SkyAndFog()
        let mode = FogMode.exponentialHeight(baseDensity: 0.025, heightFalloff: 0.06, baseHeight: 0.0)
        let alts: [Float] = [0, 10, 25, 50, 80]
        let factors = alts.map { y in
            sf.fogFactor(cameraPos: SIMD3<Float>(0, y, 0), targetPos: SIMD3<Float>(0, y, -100), mode: mode)
        }
        let decreasing = zip(factors, factors.dropFirst()).allSatisfy { $0 > $1 }
        check(
            decreasing && factors.first! > 0.85 && factors.last! < 0.05,
            String(format: "height fog clears with altitude: y=0 -> %.3f (valley) vs y=80 -> %.4f (peak)",
                   factors.first!, factors.last!)
        )
    }

    // Check 10: Height fog integral is finite and continuous across horizontal ray (dy == 0)
    do {
        let sf = SkyAndFog()
        let mode = FogMode.exponentialHeight(baseDensity: 0.02, heightFalloff: 0.05, baseHeight: 0.0)
        let fZero = sf.fogFactor(cameraPos: SIMD3<Float>(0, 10, 0), targetPos: SIMD3<Float>(0, 10.0, -80), mode: mode)
        let fTiny = sf.fogFactor(cameraPos: SIMD3<Float>(0, 10, 0), targetPos: SIMD3<Float>(0, 10.0005, -80), mode: mode)
        let fSmall = sf.fogFactor(cameraPos: SIMD3<Float>(0, 10, 0), targetPos: SIMD3<Float>(0, 10.05, -80), mode: mode)
        check(
            fZero.isFinite && fTiny.isFinite && abs(fZero - fTiny) < 1e-4 && abs(fZero - fSmall) < 2e-3,
            String(format: "height fog continuous at dy=0 (f0=%.5f, fTiny=%.5f, no divide-by-zero NaN)", fZero, fTiny)
        )
    }

    // Check 11: Aerial perspective fog color warms when looking toward sun vs away from sun
    do {
        let sunset = SkyAndFog(sky: SkyConfig.fromSunAngles(elevationDegrees: 8.0, azimuthDegrees: 0.0))
        let towardSun = sunset.fogColor(viewDirection: SIMD3<Float>(0, 0.05, -1))
        let awayFromSun = sunset.fogColor(viewDirection: SIMD3<Float>(0, 0.05, 1))
        let warmToward = towardSun.x / max(towardSun.z, 1e-4)
        let warmAway = awayFromSun.x / max(awayFromSun.z, 1e-4)
        check(
            warmToward > warmAway * 1.25 && luminance(towardSun) > luminance(awayFromSun),
            String(format: "aerial fog warms toward sun (R/B=%.2f) vs away (R/B=%.2f)", warmToward, warmAway)
        )
    }

    // Check 12: Determinism across repeated grid evaluations
    do {
        func sampleGrid() -> [SIMD3<Float>] {
            let sf = SkyAndFog(sky: SkyConfig.fromSunAngles(elevationDegrees: 12.0, azimuthDegrees: 25.0))
            let mode = FogMode.exponentialHeight(baseDensity: 0.018, heightFalloff: 0.05, baseHeight: 0.0)
            var out: [SIMD3<Float>] = []
            for i in 0..<40 {
                let a = Float(i) * 0.15
                let target = SIMD3<Float>(sin(a) * 120.0, Float(i % 10) * 4.0, -cos(a) * 120.0)
                let (c, _) = sf.applyFog(surfaceColor: SIMD3<Float>(0.2, 0.3, 0.25), cameraPos: SIMD3<Float>(0, 5, 0), targetPos: target, mode: mode)
                out.append(c)
            }
            return out
        }
        let g1 = sampleGrid()
        let g2 = sampleGrid()
        check(g1 == g2, "determinism: 40-ray sky + height-fog evaluations are bit-identical")
    }

    // Benchmark: 100,000 analytic sky + height-fog evaluations (Apple Silicon laptop class)
    do {
        let sf = SkyAndFog(sky: SkyConfig.fromSunAngles(elevationDegrees: 10.0, azimuthDegrees: 15.0))
        let mode = FogMode.exponentialHeight(baseDensity: 0.015, heightFalloff: 0.05, baseHeight: 0.0)
        let count = 100_000
        let t0 = Date()
        var acc: Float = 0
        for i in 0..<count {
            let fi = Float(i) * 0.001
            let target = SIMD3<Float>(sin(fi) * 100.0, 5.0 + cos(fi) * 20.0, -120.0)
            let (c, _) = sf.applyFog(surfaceColor: SIMD3<Float>(0.2, 0.25, 0.2), cameraPos: SIMD3<Float>(0, 4, 0), targetPos: target, mode: mode)
            acc += c.x
        }
        let ms = Date().timeIntervalSince(t0) * 1000.0
        let nsEach = (ms * 1_000_000.0) / Double(count)
        print(String(format: "[BENCH] %d sky+height-fog evaluations: %.2f ms (%.1f ns/eval, acc=%.1f)", count, ms, nsEach, acc))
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
