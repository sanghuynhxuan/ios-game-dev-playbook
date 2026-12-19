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

let defaultCfg = WaterConfig()

// 1. Calm water (zero amplitude) returns height 0 and exact normal (0, 1, 0)
do {
    let calmWaves = [
        WaveComponent(direction: SIMD2<Float>(1, 0), amplitude: 0.0, wavelength: 4.0, steepness: 0.0),
        WaveComponent(direction: SIMD2<Float>(0, 1), amplitude: 0.0, wavelength: 2.0, steepness: 0.0),
    ]
    let g = evaluateGerstnerSurface(restXZ: SIMD2<Float>(3.2, -1.7), time: 2.5, waves: calmWaves)
    let h = evaluateHeightFieldWave(xz: SIMD2<Float>(3.2, -1.7), time: 2.5, waves: calmWaves)
    let errG = simd_length(g.normal - SIMD3<Float>(0, 1, 0))
    let errH = simd_length(h.normal - SIMD3<Float>(0, 1, 0))
    check(abs(g.position.y) < 1e-6 && abs(h.height) < 1e-6 && errG < 1e-6 && errH < 1e-6,
          "calm water returns height 0 and exact normal (0, 1, 0)")
}

// 2. Analytic height-field normal matches central finite-difference gradient within 1e-3
do {
    let eps: Float = 1e-3
    var maxErr: Float = 0.0
    for iz in -2...2 {
        for ix in -2...2 {
            let p = SIMD2<Float>(Float(ix) * 1.15, Float(iz) * 1.15)
            let analytic = evaluateHeightFieldWave(xz: p, time: 1.7, waves: defaultCfg.waves).normal
            let hx1 = evaluateHeightFieldWave(xz: p + SIMD2<Float>(eps, 0), time: 1.7, waves: defaultCfg.waves).height
            let hx0 = evaluateHeightFieldWave(xz: p - SIMD2<Float>(eps, 0), time: 1.7, waves: defaultCfg.waves).height
            let hz1 = evaluateHeightFieldWave(xz: p + SIMD2<Float>(0, eps), time: 1.7, waves: defaultCfg.waves).height
            let hz0 = evaluateHeightFieldWave(xz: p - SIMD2<Float>(0, eps), time: 1.7, waves: defaultCfg.waves).height
            let fdNormal = simd_normalize(SIMD3<Float>(-(hx1 - hx0) / (2 * eps), 1.0, -(hz1 - hz0) / (2 * eps)))
            maxErr = max(maxErr, simd_length(analytic - fdNormal))
        }
    }
    check(maxErr < 1e-3,
          "analytic height-field normal matches finite-difference gradient (max err \(String(format: "%.6f", maxErr)))")
}

// 3. Analytic Gerstner normal matches finite-difference surface tangents within 1e-3
do {
    let eps: Float = 1e-3
    var maxErr: Float = 0.0
    for iz in -2...2 {
        for ix in -2...2 {
            let p = SIMD2<Float>(Float(ix) * 1.2, Float(iz) * 1.2)
            let s = evaluateGerstnerSurface(restXZ: p, time: 2.1, waves: defaultCfg.waves)
            let px1 = evaluateGerstnerSurface(restXZ: p + SIMD2<Float>(eps, 0), time: 2.1, waves: defaultCfg.waves).position
            let px0 = evaluateGerstnerSurface(restXZ: p - SIMD2<Float>(eps, 0), time: 2.1, waves: defaultCfg.waves).position
            let pz1 = evaluateGerstnerSurface(restXZ: p + SIMD2<Float>(0, eps), time: 2.1, waves: defaultCfg.waves).position
            let pz0 = evaluateGerstnerSurface(restXZ: p - SIMD2<Float>(0, eps), time: 2.1, waves: defaultCfg.waves).position
            let fdDx = (px1 - px0) / (2 * eps)
            let fdDz = (pz1 - pz0) / (2 * eps)
            let fdN = simd_normalize(simd_cross(fdDz, fdDx))
            maxErr = max(maxErr, simd_length(s.normal - fdN))
        }
    }
    check(maxErr < 1e-3,
          "analytic Gerstner normal matches finite-difference cross(dP/dz, dP/dx) (max err \(String(format: "%.6f", maxErr)))")
}

// 4. Steepness sum clamping <= 1.0 prevents self-intersecting Gerstner wave loops
do {
    let oversteep = [
        WaveComponent(direction: SIMD2<Float>(1, 0), amplitude: 0.25, wavelength: 4.0, steepness: 0.7),
        WaveComponent(direction: SIMD2<Float>(0.9, 0.4), amplitude: 0.18, wavelength: 3.0, steepness: 0.6),
        WaveComponent(direction: SIMD2<Float>(0.7, -0.7), amplitude: 0.10, wavelength: 2.0, steepness: 0.5),
    ]
    let clamped = clampWaveSteepness(oversteep, maxSum: 0.90)
    let sum = totalSteepness(clamped)
    var minJac: Float = 10.0
    for i in 0..<200 {
        let x = Float(i) * 0.08
        let s = evaluateGerstnerSurface(restXZ: SIMD2<Float>(x, 0.5), time: 0.9, waves: clamped)
        // 2D horizontal Jacobian determinant: dPx/dx * dPz/dz - dPx/dz * dPz/dx > 0 means no fold/loop.
        let jac = s.dPdx.x * s.dPdz.z - s.dPdz.x * s.dPdx.z
        minJac = min(minJac, jac)
    }
    check(sum <= 0.9001 && minJac > 0.0,
          "clamped steepness sum (\(String(format: "%.3f", sum))) <= 1 prevents loops (min Jacobian \(String(format: "%.3f", minJac)) > 0)")
}

// 5. Beer-Lambert transmittance decays monotonically with depth and absorbs R > G > B
do {
    let a = defaultCfg.absorptionRGB
    let t0 = beerLambertTransmittance(depth: 0.0, absorptionRGB: a)
    var prev = t0
    var monotonic = true
    var rgbOrdered = true
    for step in 1...15 {
        let d = Float(step)
        let t = beerLambertTransmittance(depth: d, absorptionRGB: a)
        if t.x >= prev.x || t.y >= prev.y || t.z >= prev.z { monotonic = false }
        if !(t.x < t.y && t.y < t.z) { rgbOrdered = false }
        prev = t
    }
    let t4 = beerLambertTransmittance(depth: 4.0, absorptionRGB: a)
    check(simd_length(t0 - .one) < 1e-6 && monotonic && rgbOrdered,
          "Beer-Lambert decays monotonically with R<G<B (at 4m: R=\(String(format: "%.3f", t4.x)), G=\(String(format: "%.3f", t4.y)), B=\(String(format: "%.3f", t4.z)))")
}

// 6. Schlick Fresnel equals ~0.02 at normal incidence and ~1.0 at grazing angle
do {
    let fNormal = schlickFresnel(cosTheta: 1.0, f0: 0.02)
    let f60 = schlickFresnel(cosTheta: cos(Float.pi / 3.0), f0: 0.02)
    let fGrazing = schlickFresnel(cosTheta: 0.0, f0: 0.02)
    check(abs(fNormal - 0.02) < 1e-6 && abs(fGrazing - 1.0) < 1e-6 && f60 > fNormal && f60 < fGrazing,
          "Schlick Fresnel: normal=\(String(format: "%.3f", fNormal)), 60deg=\(String(format: "%.3f", f60)), grazing=\(String(format: "%.3f", fGrazing))")
}

// 7. Shoreline foam activates near shore (depth < foamDepth) and vanishes in deep water
do {
    var nearFoamSum: Float = 0.0
    for i in 0..<20 {
        nearFoamSum += shorelineFoamMask(depth: 0.08, xz: SIMD2<Float>(Float(i) * 0.4, 0.2), time: 1.2, config: defaultCfg)
    }
    let avgNear = nearFoamSum / 20.0
    let deepFoam = shorelineFoamMask(depth: defaultCfg.foamDepth + 0.1, xz: SIMD2<Float>(1.0, 2.0), time: 1.2, config: defaultCfg)
    let veryDeep = shorelineFoamMask(depth: 8.0, xz: SIMD2<Float>(1.0, 2.0), time: 1.2, config: defaultCfg)
    check(avgNear > 0.55 && deepFoam == 0.0 && veryDeep == 0.0,
          "shoreline foam active near shore (avg \(String(format: "%.2f", avgNear))) and 0.0 in deep water")
}

// 8. Blinn-Phong sun glitter peaks when normal aligns with half vector
do {
    let view = simd_normalize(SIMD3<Float>(0, 0.35, 0.94))
    let sun = simd_normalize(SIMD3<Float>(0, 0.35, -0.94))
    let halfV = simd_normalize(view + sun) // (0, 1, 0)
    let peak = sunGlitterSpecular(normal: halfV, viewDir: view, sunDir: sun, shininess: 180.0, intensity: 4.0)
    let off = sunGlitterSpecular(normal: simd_normalize(SIMD3<Float>(0.35, 0.93, 0.0)), viewDir: view, sunDir: sun, shininess: 180.0, intensity: 4.0)
    check(abs(peak - 4.0) < 1e-4 && off < 0.01,
          "sun glitter peaks at half-vector alignment (\(String(format: "%.2f", peak))) and drops off-angle (\(String(format: "%.5f", off)))")
}

// 9. Explicit dt stepping advances wave phase cleanly without discontinuities
do {
    var t: Float = 0.0
    let dt: Float = 1.0 / 60.0
    var prevY = evaluateGerstnerSurface(restXZ: SIMD2<Float>(1.0, 2.0), time: t, waves: defaultCfg.waves).position.y
    var maxStepJump: Float = 0.0
    var totalDelta: Float = 0.0
    for _ in 0..<60 {
        t += dt
        let y = evaluateGerstnerSurface(restXZ: SIMD2<Float>(1.0, 2.0), time: t, waves: defaultCfg.waves).position.y
        let jump = abs(y - prevY)
        maxStepJump = max(maxStepJump, jump)
        totalDelta += jump
        prevY = y
    }
    check(maxStepJump < 0.05 && totalDelta > 0.25,
          "60 explicit dt steps advance wave smoothly (max step \(String(format: "%.4f", maxStepJump))m, travel \(String(format: "%.3f", totalDelta))m)")
}

// 10. Full shaded water transitions from bright shallow turquoise to dark deep navy
do {
    let view = simd_normalize(SIMD3<Float>(0, 0.85, 0.52))
    let sun = simd_normalize(SIMD3<Float>(0.3, 0.7, -0.6))
    let sand = SIMD3<Float>(0.76, 0.68, 0.52)
    let sky = SIMD3<Float>(0.42, 0.65, 0.92)
    let sunCol = SIMD3<Float>(1.0, 0.95, 0.85)
    let shallow = shadeWaterPoint(xz: SIMD2<Float>(2.0, 1.0), depth: 0.75, time: 0.5, viewDir: view, sunDir: sun, seabedColor: sand, skyColor: sky, sunColor: sunCol, config: defaultCfg)
    let deep = shadeWaterPoint(xz: SIMD2<Float>(2.0, 1.0), depth: 12.0, time: 0.5, viewDir: view, sunDir: sun, seabedColor: sand, skyColor: sky, sunColor: sunCol, config: defaultCfg)
    let shallowLum = simd_dot(shallow, SIMD3<Float>(0.299, 0.587, 0.114))
    let deepLum = simd_dot(deep, SIMD3<Float>(0.299, 0.587, 0.114))
    check(shallowLum > deepLum * 2.0 && deep.z > deep.x,
          "water shifts from bright shallow turquoise (lum \(String(format: "%.3f", shallowLum))) to deep navy (lum \(String(format: "%.3f", deepLum)))")
}

// 11. Negative depth safely clamps Beer-Lambert transmittance to (1, 1, 1)
do {
    let tNeg = beerLambertTransmittance(depth: -2.0, absorptionRGB: defaultCfg.absorptionRGB)
    check(simd_length(tNeg - .one) < 1e-6,
          "negative depth clamps Beer-Lambert transmittance safely to (1, 1, 1)")
}

// 12. Determinism across repeated evaluations
do {
    func samplePatch() -> SIMD3<Float> {
        var acc = SIMD3<Float>.zero
        let view = simd_normalize(SIMD3<Float>(0, 0.6, 0.8))
        let sun = simd_normalize(SIMD3<Float>(0.4, 0.5, -0.75))
        for y in 0..<32 {
            for x in 0..<32 {
                let xz = SIMD2<Float>(Float(x) * 0.3, Float(y) * 0.3)
                acc += shadeWaterPoint(
                    xz: xz,
                    depth: Float(y) * 0.25,
                    time: 1.4,
                    viewDir: view,
                    sunDir: sun,
                    seabedColor: SIMD3<Float>(0.74, 0.66, 0.50),
                    skyColor: SIMD3<Float>(0.45, 0.68, 0.95),
                    sunColor: SIMD3<Float>(1.0, 0.94, 0.82),
                    config: defaultCfg
                )
            }
        }
        return acc
    }
    check(samplePatch() == samplePatch(), "water surface evaluation is bit-identical across runs")
}

// Benchmark (Apple Silicon laptop class)
do {
    let count = 100_000
    let t0 = DispatchTime.now().uptimeNanoseconds
    var sumY: Float = 0
    for i in 0..<count {
        let xz = SIMD2<Float>(Float(i & 255) * 0.25, Float(i >> 8) * 0.25)
        let s = evaluateGerstnerSurface(restXZ: xz, time: 1.5, waves: defaultCfg.waves)
        sumY += s.position.y + s.normal.y
    }
    let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
    print(String(format: "BENCH(Apple Silicon laptop class): 100k 4-wave Gerstner evals = %.2f ms (checksum %.1f)", elapsedMs, sumY))
}

if failCount > 0 {
    print("FAILED \(failCount) checks")
    exit(1)
}
print("all checks PASS")
