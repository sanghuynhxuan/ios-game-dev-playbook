import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}
let n: Float = 0.1, f: Float = 1000

// 1. endpoints
check(abs(depthStandard(n, near: n, far: f)) < 1e-6 && abs(depthStandard(f, near: n, far: f) - 1) < 1e-6, "standard depth: 0 at near, 1 at far")
check(abs(depthReverse(n, near: n, far: f) - 1) < 1e-6 && abs(depthReverse(f, near: n, far: f)) < 1e-6, "reverse depth: 1 at near, 0 at far")

// 2. most of the standard range is used up close: depth at 1% of the far distance
let d10 = depthStandard(10, near: n, far: f)
check(d10 > 0.989, "standard depth at z=10 is already \(d10) (99% of the range is used within 10 units)")

// 3. matrix coefficients agree with the formulas
let ps = projectionStandard(near: n, far: f), pr = projectionReverse(near: n, far: f)
var ok = true
for z in [Float(0.5), 3, 80, 700] {
    let std = (ps.a * -z + ps.b) / z, rev = (pr.a * -z + pr.b) / z
    if abs(std - depthStandard(z, near: n, far: f)) > 1e-5 || abs(rev - depthReverse(z, near: n, far: f)) > 1e-5 { ok = false }
}
check(ok, "projection row (a, b) reproduces both depth formulas")

// 4. analytic 24 bit resolution at z = 500 and the near plane effect
let r24 = resolutionUnorm(500, bits: 24, near: n, far: f)
check(abs(r24 - 0.149) < 0.01, "24 bit standard depth, near 0.1, at z=500: resolution \(r24) units")
let r24n001 = resolutionUnorm(500, bits: 24, near: 0.01, far: f)
check(abs(r24n001 / r24 - 10) < 0.5, "near plane 10x closer makes the far resolution 10x worse (\(r24n001 / r24)x)")
let r16 = resolutionUnorm(50, bits: 16, near: n, far: f), r24b = resolutionUnorm(50, bits: 24, near: n, far: f)
check(abs(r16 / r24b - 257) < 5, "16 bit is 257x coarser than 24 bit")

// 5. float standard is no better than 24 bit near the far plane, reverse-Z float is thousands of times better
let rs = resolutionFloatStandard(500, near: n, far: f), rr = resolutionFloatReverse(500, near: n, far: f)
check(rs > 0.05 && rs / rr > 1000, "z=500: float standard \(rs), float reverse \(rr), a \(rs / rr)x gain")

// 6. how the resolution grows with distance
let stdRatio = resolutionUnorm(900, bits: 24, near: n, far: f) / resolutionUnorm(1, bits: 24, near: n, far: f)
let revRatio = resolutionFloatReverse(900, near: n, far: f) / resolutionFloatReverse(1, near: n, far: f)
check(stdRatio > 1e5 && revRatio < 5000, "resolution at z=900 vs z=1: standard \(stdRatio)x worse, reverse float \(revRatio)x")

// 7. empirical measurement (count value changes over a span) matches the analytic estimate within 2x
let emp2 = empiricalResolution(500, span: 20, steps: 20000) { quantizeUnorm(depthStandardD($0, near: n, far: f), bits: 24) }
check(emp2 / r24 < 2 && r24 / emp2 < 2, "measured 24 bit resolution \(emp2) vs analytic \(r24)")
let emp = empiricalResolution(500, span: 0.2, steps: 20000) { Double(depthReverse($0, near: n, far: f)) }
check(emp / rr < 4 && rr / emp < 4, "measured reverse float resolution \(emp) vs analytic \(rr) (z itself is a float with spacing 3e-5 here)")

// 8. z-fighting is a probability: two surfaces 0.05 apart
let gap: Float = 0.05
let stdStore: (Float) -> Double = { quantizeUnorm(depthStandardD($0, near: n, far: f), bits: 24) }
let revStore: (Float) -> Double = { Double(depthReverse($0, near: n, far: f)) }
let fStd20 = resolveFraction(20, gap: gap, span: 10, samples: 4000, store: stdStore)
let fStd500 = resolveFraction(500, gap: gap, span: 10, samples: 4000, store: stdStore)
let fRev500 = resolveFraction(500, gap: gap, span: 10, samples: 4000, store: revStore)
check(fStd20 > 0.99, "24 bit standard, gap 0.05 at z=20: separable \(Int(fStd20 * 100))% of the time")
check(fStd500 > 0.2 && fStd500 < 0.45, "24 bit standard at z=500: separable only \(Int(fStd500 * 100))% (theory gap/resolution = \(gap / r24)), the rest is z-fighting")
check(fRev500 > 0.99, "reverse-Z float at z=500: separable \(Int(fRev500 * 100))%")

// 9. infinite far plane
check(abs(depthReverseInfinite(50, near: n) - depthReverse(50, near: n, far: 1e9)) < 1e-6, "infinite far reverse depth is just near / z")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
