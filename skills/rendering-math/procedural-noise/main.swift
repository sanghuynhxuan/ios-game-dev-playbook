import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}
func samples(_ f: (Float, Float) -> Float) -> [Float] {
    var v = [Float](); for j in 0..<100 { for i in 0..<100 { v.append(f(Float(i) * 0.137 + 0.01, Float(j) * 0.113 + 0.02)) } }; return v
}

check(valueNoise(3.7, 8.2, seed: 5) == valueNoise(3.7, 8.2, seed: 5) && perlin(-2.3, 4.4) == perlin(-2.3, 4.4) && simplex(1.1, 2.2) == simplex(1.1, 2.2), "deterministic: same input, same output")
check(hash2(1, 2, seed: 0) != hash2(2, 1, seed: 0) && hash2(0, 0, seed: 0) != hash2(0, 1, seed: 0), "hash separates neighbors and swapped coordinates")
check(valueNoise(3.7, 8.2, seed: 1) != valueNoise(3.7, 8.2, seed: 2) && perlin(3.7, 8.2, seed: 1) != perlin(3.7, 8.2, seed: 2), "different seeds give different fields")

let vs = samples { valueNoise($0, $1) }, ps = samples { perlin($0, $1) }, ss = samples { simplex($0, $1) }
check(vs.min()! >= 0 && vs.max()! <= 1, "value noise stays in 0...1 (\(vs.min()!)...\(vs.max()!))")
check(ps.min()! >= -1.05 && ps.max()! <= 1.05 && ps.min()! < -0.4 && ps.max()! > 0.4, "perlin stays within about -1...1 (\(ps.min()!)...\(ps.max()!))")
check(ss.min()! >= -1.1 && ss.max()! <= 1.1 && ss.min()! < -0.4 && ss.max()! > 0.4, "simplex stays within about -1...1 (\(ss.min()!)...\(ss.max()!))")
check((0..<20).allSatisfy { abs(perlin(Float($0), Float(7 - $0))) < 1e-6 }, "perlin is exactly 0 at integer lattice points")

var maxStep: Float = 0
for i in 0..<2000 { let x = Float(i) * 0.001; maxStep = max(maxStep, abs(perlin(x + 0.001, 2.3) - perlin(x, 2.3))) }
check(maxStep < 0.01, "continuous: biggest step of 0.001 is \(maxStep)")
var seam: Float = 0
for k in 0..<50 { let y = Float(k) * 0.13; seam = max(seam, abs(valueNoise(4 - 1e-4, y) - valueNoise(4 + 1e-4, y))) }
check(seam < 0.01, "no seam across a lattice cell border (\(seam))")

let f1 = samples { fbm($0, $1, octaves: 1) }, f5 = samples { fbm($0, $1, octaves: 5) }
check(f5.min()! >= -1 && f5.max()! <= 1, "normalized fbm stays in -1...1 (\(f5.min()!)...\(f5.max()!))")
func extrema(_ f: (Float, Float) -> Float) -> Int {
    var n = 0, prev = f(0.005, 1.7) - f(0, 1.7)
    for i in 1..<2000 { let x = Float(i) * 0.005; let d = f(x + 0.005, 1.7) - f(x, 1.7); if d * prev < 0 { n += 1 }; prev = d }
    return n
}
check(extrema { fbm($0, $1, octaves: 6) } > extrema { fbm($0, $1, octaves: 1) } * 2, "more octaves means more fine detail (more local extrema along a line)")
check(f1 != f5, "octave count changes the field")

let a = (0..<50).map { warped(Float($0) * 0.2, 1.0) }, b = (0..<50).map { fbm(Float($0) * 0.2, 1.0) }
check(a != b && a.allSatisfy { $0 >= -1 && $0 <= 1 }, "domain warp differs from plain fbm and stays in range")
check(abs(tileableValue(0.3, 0.6, period: 4) - tileableValue(4.3, 8.6, period: 4)) < 1e-6, "tileable value noise repeats with its period")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
