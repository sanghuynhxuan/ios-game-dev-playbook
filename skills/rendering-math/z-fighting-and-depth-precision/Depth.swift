import Foundation
import simd

/// z is the positive distance along the view direction (view space z = -z).
/// Standard depth: 0 at near, 1 at far. Reverse-Z: 1 at near, 0 at far.
func depthStandard(_ z: Float, near n: Float, far f: Float) -> Float { f * (z - n) / (z * (f - n)) }
func depthReverse(_ z: Float, near n: Float, far f: Float) -> Float { n * (f - z) / (z * (f - n)) }
/// Reverse-Z with the far plane at infinity: the simplest and most precise form.
func depthReverseInfinite(_ z: Float, near n: Float) -> Float { n / z }

/// Matrices as 4x4 (clip z row), right handed view space (camera looks down -Z), Metal depth range.
func projectionStandard(near n: Float, far f: Float) -> (a: Float, b: Float) {   // z_clip = a * zView + b, w = -zView
    (f / (n - f), n * f / (n - f))
}
func projectionReverse(near n: Float, far f: Float) -> (a: Float, b: Float) {
    (n / (f - n), n * f / (f - n))
}

/// Round a [0,1] depth to an n-bit unorm depth buffer.
func quantizeUnorm(_ d: Double, bits: Int) -> Double {
    let m = Double((1 << bits) - 1)
    return (d * m).rounded() / m
}
/// Same formula in Double, to isolate the effect of the depth buffer format from float rounding in the computation.
func depthStandardD(_ z: Float, near n: Float, far f: Float) -> Double {
    let z = Double(z), n = Double(n), f = Double(f)
    return f * (z - n) / (z * (f - n))
}

/// Analytic distance resolution: the smallest change in z that can change the stored depth.
/// delta z = (depth step) / |d depth / d z|
func derivativeStandard(_ z: Float, near n: Float, far f: Float) -> Float { f * n / (z * z * (f - n)) }
func resolutionUnorm(_ z: Float, bits: Int, near n: Float, far f: Float) -> Float {
    (1 / Float((1 << bits) - 1)) / derivativeStandard(z, near: n, far: f)
}
func resolutionFloatStandard(_ z: Float, near n: Float, far f: Float) -> Float {
    depthStandard(z, near: n, far: f).ulp / derivativeStandard(z, near: n, far: f)
}
func resolutionFloatReverse(_ z: Float, near n: Float, far f: Float) -> Float {
    depthReverse(z, near: n, far: f).ulp / derivativeStandard(z, near: n, far: f)   // same |derivative|
}

/// Measure the resolution by experiment: walk z over [z, z + span] in small steps and count how often the stored value changes.
/// resolution = span / number of changes. (A "smallest dz that changes it" search is wrong: it depends on where inside a
/// quantization step you start, and can be arbitrarily small.)
func empiricalResolution(_ z: Float, span: Float, steps: Int, store: (Float) -> Double) -> Float {
    var changes = 0
    var last = store(z)
    for i in 1...steps {
        let v = store(z + span * Float(i) / Float(steps))
        if v != last { changes += 1; last = v }
    }
    return span / Float(max(changes, 1))
}

/// Fraction of nearby z positions at which two surfaces `gap` apart get different stored depths.
/// 1.0 = always separable, about gap / resolution when the gap is below the resolution (that is z-fighting).
func resolveFraction(_ z: Float, gap: Float, span: Float, samples: Int, store: (Float) -> Double) -> Float {
    var ok = 0
    for i in 0..<samples {
        let zz = z + span * Float(i) / Float(samples)
        if store(zz) != store(zz + gap) { ok += 1 }
    }
    return Float(ok) / Float(samples)
}
