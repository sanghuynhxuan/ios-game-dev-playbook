import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
func samples(_ e: Ease, _ n: Int = 1000) -> [Double] { (0...n).map { ease(e, Double($0) / Double(n)) } }

// 1. endpoints
var endsOK = true
for e in Ease.allCases {
    let tol = e == .springOut ? 0.01 : 1e-9
    if abs(ease(e, 0)) > tol || abs(ease(e, 1) - 1) > tol { endsOK = false; print("  bad ends: \(e)") }
}
check(endsOK, "every curve starts at 0 and ends at 1 (spring within 0.01)")

// 2. input is clamped
check(Ease.allCases.allSatisfy { ease($0, -5) == ease($0, 0) && ease($0, 7) == ease($0, 1) }, "inputs below 0 and above 1 are clamped")

// 3. monotonic curves never go backwards or outside 0...1
let monotonic: [Ease] = [.linear, .quadIn, .quadOut, .quadInOut, .cubicIn, .cubicOut, .cubicInOut, .sineInOut, .expoOut, .circOut]
check(monotonic.allSatisfy { e in let s = samples(e); return zip(s, s.dropFirst()).allSatisfy { $0 <= $1 + 1e-12 } && s.allSatisfy { $0 >= -1e-12 && $0 <= 1 + 1e-12 } },
      "quad, cubic, sine, expo and circ are monotonic and stay in 0...1")

// 4. in/out symmetry
check(abs(ease(.quadOut, 0.3) - (1 - ease(.quadIn, 0.7))) < 1e-12 && abs(ease(.cubicOut, 0.3) - (1 - ease(.cubicIn, 0.7))) < 1e-12, "out curves are mirrored in curves")
check([Ease.quadInOut, .cubicInOut, .sineInOut, .backInOut].allSatisfy { e in
    stride(from: 0.0, through: 1.0, by: 0.05).allSatisfy { abs(ease(e, $0) + ease(e, 1 - $0) - 1) < 1e-9 } },
      "inOut curves are point-symmetric around (0.5, 0.5)")

// 5. back overshoots by about 10%, backIn dips below zero first
let backPeak = samples(.backOut).max()!
let backDip = samples(.backIn).min()!
check(abs(backPeak - 1.1) < 0.005 && backDip < -0.09 && backDip > -0.12, "backOut peaks near 1.10 and backIn dips near -0.10")

// 6. elastic and spring cross the target several times
func crossings(_ s: [Double]) -> Int { zip(s, s.dropFirst()).filter { ($0 > 1) != ($1 > 1) }.count }
check(crossings(samples(.elasticOut)) >= 4 && crossings(samples(.springOut)) >= 2, "elasticOut crosses 1 at least 4 times, springOut at least 2")

// 7. bounce: stays within 0...1 and hits known values
let b = samples(.bounceOut)
check(b.allSatisfy { $0 >= 0 && $0 <= 1 + 1e-12 } && abs(ease(.bounceOut, 0.5) - 0.765625) < 1e-12, "bounceOut stays in 0...1 (exact value 0.765625 at t = 0.5)")
// the bounce touches the floor (value 1) repeatedly: count local maxima
var peaks = 0
for i in 1..<(b.count - 1) where b[i] >= b[i - 1] && b[i] > b[i + 1] { peaks += 1 }
check(peaks == 3, "bounceOut has 3 rebounds before settling")

// 8. well known midpoints
check(abs(ease(.quadInOut, 0.25) - 0.125) < 1e-12 && abs(ease(.cubicIn, 0.5) - 0.125) < 1e-12 && abs(ease(.sineInOut, 0.5) - 0.5) < 1e-12, "midpoint values: quadInOut(0.25)=0.125, cubicIn(0.5)=0.125")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
