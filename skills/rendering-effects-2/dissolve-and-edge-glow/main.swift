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

// 1. 2D and 3D fBm stay strictly in [0, 1] with non-trivial variation
do {
    var min2: Float = 2.0, max2: Float = -1.0
    var min3: Float = 2.0, max3: Float = -1.0
    var rng = SplitMix64(seed: 42)
    for _ in 0..<5000 {
        let p2 = SIMD2<Float>(rng.nextFloat() * 12.0 - 6.0, rng.nextFloat() * 12.0 - 6.0)
        let p3 = SIMD3<Float>(p2.x, p2.y, rng.nextFloat() * 12.0 - 6.0)
        let v2 = fbm2D(p2, octaves: 4, seed: 1337)
        let v3 = fbm3D(p3, octaves: 4, seed: 1337)
        min2 = min(min2, v2); max2 = max(max2, v2)
        min3 = min(min3, v3); max3 = max(max3, v3)
    }
    check(min2 >= 0.0 && max2 <= 1.0 && (max2 - min2) > 0.5 &&
          min3 >= 0.0 && max3 <= 1.0 && (max3 - min3) > 0.45,
          "2D/3D fBm strictly in [0, 1] (2D [\(String(format: "%.3f", min2)), \(String(format: "%.3f", max2))], 3D [\(String(format: "%.3f", min3)), \(String(format: "%.3f", max3))])")
}

// 2. progress = 0 keeps 100% pixels opaque AND produces zero glow even with non-zero edgeWidth
do {
    let cfg = DissolveConfig(edgeWidth: 0.10, charWidth: 0.05)
    var discarded = 0
    var maxGlow: Float = 0.0
    var maxChar: Float = 0.0
    for i in 0...1000 {
        let n = Float(i) / 1000.0
        let s = evaluateDissolve(noiseValue: n, progress: 0.0, baseColor: SIMD3<Float>(0.5, 0.4, 0.3), config: cfg)
        if s.discarded { discarded += 1 }
        maxGlow = max(maxGlow, s.glowFactor)
        maxChar = max(maxChar, s.charFactor)
    }
    check(discarded == 0 && maxGlow == 0.0 && maxChar == 0.0,
          "progress=0 keeps 100% opaque pixels with zero premature glow or char")
}

// 3. progress = 1 discards 100% of pixels including noise == 1.0 even with non-zero edgeWidth
do {
    let cfg = DissolveConfig(edgeWidth: 0.10, charWidth: 0.05)
    var discarded = 0
    let total = 1001
    for i in 0..<total {
        let n = Float(i) / 1000.0
        let s = evaluateDissolve(noiseValue: n, progress: 1.0, baseColor: SIMD3<Float>(0.5, 0.4, 0.3), config: cfg)
        if s.discarded { discarded += 1 }
    }
    check(discarded == total,
          "progress=1 discards 100% of pixels (\(discarded)/\(total)) including noise=1.0")
}

// 4. Glow band width on a uniform ramp matches expected fraction of pixels
do {
    let cfg = DissolveConfig(edgeWidth: 0.08, charWidth: 0.04)
    let samples = 10000
    var glowing = 0
    for i in 0..<samples {
        let n = (Float(i) + 0.5) / Float(samples)
        let s = evaluateDissolve(noiseValue: n, progress: 0.5, baseColor: SIMD3<Float>(0.4, 0.4, 0.4), config: cfg)
        if !s.discarded && s.glowFactor > 1e-4 { glowing += 1 }
    }
    let measuredFrac = Float(glowing) / Float(samples)
    // Because noise spans [0, 1] and the glow band has width edgeWidth=0.08 inside [cut, cut+edgeWidth]
    check(abs(measuredFrac - cfg.edgeWidth) < 0.005,
          "glow band fraction matches edgeWidth (\(String(format: "%.4f", measuredFrac)) vs expected \(cfg.edgeWidth))")
}

// 5. Glow peaks strictly at the cut boundary and decays monotonically to 0 inside solid region
do {
    let cfg = DissolveConfig(edgeWidth: 0.10, charWidth: 0.05)
    let cut = remappedCutThreshold(progress: 0.5, edgeWidth: cfg.edgeWidth, charWidth: cfg.charWidth)
    let atCut = evaluateDissolve(noiseValue: cut + 1e-5, progress: 0.5, baseColor: SIMD3<Float>(0.4, 0.5, 0.6), config: cfg)
    var prevGlow = atCut.glowFactor
    var monotonic = true
    for i in 1...100 {
        let d = Float(i) / 100.0 * cfg.edgeWidth
        let s = evaluateDissolve(noiseValue: cut + d, progress: 0.5, baseColor: SIMD3<Float>(0.4, 0.5, 0.6), config: cfg)
        if s.glowFactor > prevGlow + 1e-6 { monotonic = false }
        prevGlow = s.glowFactor
    }
    let insideSolid = evaluateDissolve(noiseValue: cut + cfg.edgeWidth + 0.01, progress: 0.5, baseColor: SIMD3<Float>(0.4, 0.5, 0.6), config: cfg)
    check(atCut.glowFactor > 0.99 && monotonic && insideSolid.glowFactor == 0.0,
          "glow peaks at cut (\(String(format: "%.4f", atCut.glowFactor))) and decays monotonically to 0 inside solid")
}

// 6. Charred ring sits just outside the glow band and darkens base albedo
do {
    let cfg = DissolveConfig(edgeWidth: 0.08, charWidth: 0.06)
    let base = SIMD3<Float>(0.65, 0.55, 0.45)
    let cut = remappedCutThreshold(progress: 0.5, edgeWidth: cfg.edgeWidth, charWidth: cfg.charWidth)
    let inChar = evaluateDissolve(noiseValue: cut + cfg.edgeWidth + 0.005, progress: 0.5, baseColor: base, config: cfg)
    let farSolid = evaluateDissolve(noiseValue: min(1.0, cut + cfg.edgeWidth + cfg.charWidth + 0.05), progress: 0.5, baseColor: base, config: cfg)
    let charLum = simd_dot(inChar.hdrColor, SIMD3<Float>(0.299, 0.587, 0.114))
    let solidLum = simd_dot(farSolid.hdrColor, SIMD3<Float>(0.299, 0.587, 0.114))
    check(inChar.glowFactor == 0.0 && inChar.charFactor > 0.7 && charLum < solidLum * 0.45,
          "charred ring sits outside glow (char \(String(format: "%.2f", inChar.charFactor))) and darkens surface (\(String(format: "%.3f", charLum)) vs \(String(format: "%.3f", solidLum)))")
}

// 7. Monotonic discarded area across a 64x64 procedural noise field as progress advances 0 -> 1
do {
    let cfg = DissolveConfig(edgeWidth: 0.08, charWidth: 0.04)
    let w = 64, h = 64
    var field = [Float](repeating: 0, count: w * h)
    for y in 0..<h {
        for x in 0..<w {
            field[y * w + x] = fbm2D(SIMD2<Float>(Float(x) * 0.12, Float(y) * 0.12), octaves: 4, seed: 2026)
        }
    }
    var prevCount = -1
    var monotonic = true
    var counts: [Int] = []
    for step in 0...10 {
        let p = Float(step) / 10.0
        var c = 0
        for n in field {
            if evaluateDissolve(noiseValue: n, progress: p, baseColor: .one, config: cfg).discarded {
                c += 1
            }
        }
        if c < prevCount { monotonic = false }
        prevCount = c
        counts.append(c)
    }
    check(monotonic && counts.first == 0 && counts.last == w * h,
          "discarded pixel count increases monotonically 0 -> \(w * h) (mid 50% = \(counts[5]) px)")
}

// 8. ACES filmic tone map avoids flat yellow channel clipping on HDR orange embers
do {
    let hdrEmber = SIMD3<Float>(6.0, 1.5, 0.15)
    let clamped = simd_clamp(hdrEmber, .zero, .one)
    let aces = acesFilmic(hdrEmber)
    let acesLow = acesFilmic(SIMD3<Float>(0.5, 0.5, 0.5))
    let acesHigh = acesFilmic(SIMD3<Float>(4.0, 4.0, 4.0))
    let clampedFlatRG = abs(clamped.x - clamped.y) < 1e-6 // both clipped to 1.0 -> flat yellow
    let acesPreservesHue = (aces.x - aces.y) > 0.06 && aces.x <= 1.0 && aces.z >= 0.0
    check(clampedFlatRG && acesPreservesHue && acesHigh.x > acesLow.x,
          "ACES preserves R>G channel separation (\(String(format: "%.3f", aces.x)), \(String(format: "%.3f", aces.y)), \(String(format: "%.3f", aces.z))) vs naive clamp (1.0, 1.0, 0.15)")
}

// 9. 3D fBm spatial continuity across integer lattice boundary
do {
    let a = fbm3D(SIMD3<Float>(0.999, 1.5, 2.2), octaves: 4, seed: 77)
    let b = fbm3D(SIMD3<Float>(1.001, 1.5, 2.2), octaves: 4, seed: 77)
    check(abs(a - b) < 0.02,
          "3D fBm is continuous across integer cell boundary (delta \(String(format: "%.5f", abs(a - b))))")
}

// 10. Zero edgeWidth and charWidth degrades cleanly to pure binary alpha clip without NaN
do {
    let cfg = DissolveConfig(edgeWidth: 0.0, charWidth: 0.0)
    let clipped = evaluateDissolve(noiseValue: 0.39, progress: 0.4, baseColor: SIMD3<Float>(0.5, 0.5, 0.5), config: cfg)
    let kept = evaluateDissolve(noiseValue: 0.41, progress: 0.4, baseColor: SIMD3<Float>(0.5, 0.5, 0.5), config: cfg)
    check(clipped.discarded && !kept.discarded && kept.glowFactor == 0.0 && kept.charFactor == 0.0 && kept.ldrColor.x.isFinite,
          "zero edgeWidth/charWidth reduces cleanly to binary clip with no NaNs")
}

// 11. Interior solid pixels far from the cut retain untouched base color
do {
    let cfg = DissolveConfig(edgeWidth: 0.08, charWidth: 0.04)
    let base = SIMD3<Float>(0.32, 0.48, 0.72)
    let s = evaluateDissolve(noiseValue: 0.95, progress: 0.3, baseColor: base, config: cfg)
    check(!s.discarded && simd_length(s.hdrColor - base) < 1e-6,
          "solid pixels past glow+char keep exact untouched base HDR color")
}

// 12. Determinism across repeated 64x64 evaluations
do {
    func evalGrid() -> SIMD3<Float> {
        let cfg = DissolveConfig()
        var sum = SIMD3<Float>.zero
        for y in 0..<64 {
            for x in 0..<64 {
                let n = fbm2D(SIMD2<Float>(Float(x) * 0.1, Float(y) * 0.1), octaves: 4, seed: 99)
                let s = evaluateDissolve(noiseValue: n, progress: 0.45, baseColor: SIMD3<Float>(0.4, 0.5, 0.6), config: cfg)
                sum += s.ldrColor
            }
        }
        return sum
    }
    check(evalGrid() == evalGrid(), "64x64 procedural dissolve evaluation is bit-identical across runs")
}

// Benchmark (Apple Silicon laptop class)
do {
    let cfg = DissolveConfig()
    let nPx = 256 * 256
    let t0 = DispatchTime.now().uptimeNanoseconds
    var kept = 0
    for i in 0..<nPx {
        let x = Float(i & 255) * 0.08
        let y = Float(i >> 8) * 0.08
        let n = fbm2D(SIMD2<Float>(x, y), octaves: 4, seed: 1337)
        let s = evaluateDissolve(noiseValue: n, progress: 0.45, baseColor: SIMD3<Float>(0.4, 0.5, 0.6), config: cfg)
        if !s.discarded { kept += 1 }
    }
    let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
    print(String(format: "BENCH(Apple Silicon laptop class): 256x256 4-octave fBm + dissolve + ACES = %.2f ms (%d kept px)", elapsedMs, kept))
}

if failCount > 0 {
    print("FAILED \(failCount) checks")
    exit(1)
}
print("all checks PASS")
