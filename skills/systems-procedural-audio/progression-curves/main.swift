import Foundation

var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
let g = 0.08           // earn rate grows 8% of base per level
let N = 30
// Design targets: level 1 takes 2 minutes, level 30 takes 40 minutes
let fit = fitPoly(m1: 2, mN: 40, n: N, growth: g)
guard case .poly(_, let p) = fit else { fatalError() }
print("fitted exponent p = \(String(format: "%.3f", p))")
let lin = Curve.linear(a: 2)                      // naive
let expo = Curve.exp(k: 2, g: 1.12)

check(abs(minutes(fit, level: 1, base: 1, growth: g) - 2) < 1e-9, "fit: level 1 takes 2.00 minutes")
check(abs(minutes(fit, level: N, base: 1, growth: g) - 40) < 0.01, "fit: level 30 takes 40 minutes (within 0.01)")
check((1..<N).allSatisfy { fit.cost($0 + 1) > fit.cost($0) }, "cost strictly increasing per level")
check(fit.level(forXP: fit.total(toReach: 17)) == 17 && fit.level(forXP: fit.total(toReach: 17) - 0.001) == 16, "level(forXP:) inverts total(toReach:) at the boundary")

let hours = cumulativeMinutes(fit, toReach: N, base: 1, growth: g) / 60
print("total time to level 30: \(String(format: "%.1f", hours)) h")
check(hours > 3 && hours < 15, "total time to level 30 is in the 3 to 15 hour design band (\(String(format: "%.1f", hours)) h)")

// pacing smoothness: from level 4 on, each level takes at most 1.25x the previous one
let ms = (1..<N).map { minutes(fit, level: $0, base: 1, growth: g) }
let maxStep = zip(ms, ms.dropFirst()).dropFirst(3).map { $1 / $0 }.max()!
check(maxStep < 1.25, "fitted curve: from level 4 on, no level is more than 1.25x slower than the last (max \(String(format: "%.3f", maxStep)))")

// exponential keeps compounding past the design range, polynomial does not
let expGrow = expo.cost(60) / expo.cost(30), polyGrow = fit.cost(60) / fit.cost(30)
check(expGrow > 20 && polyGrow < 3, "levels 30 to 60: exponential cost x\(Int(expGrow)), polynomial x\(String(format: "%.1f", polyGrow))")
let linRatio = minutes(lin, level: N, base: 1, growth: g) / minutes(lin, level: 1, base: 1, growth: g)
check(linRatio < 12, "linear: level 30 takes only \(String(format: "%.1f", linRatio))x level 1 (feels flat late)")

// stat scaling: mismatched growth drifts time-to-kill
func ttkAt(_ l: Int, hpMul: Double, dmgMul: Double) -> Double { ttk(enemyHP: stat(base: 100, perLevel: hpMul, level: l), playerDPS: stat(base: 20, perLevel: dmgMul, level: l)) }
let drift = ttkAt(30, hpMul: 1.12, dmgMul: 1.10) / ttkAt(1, hpMul: 1.12, dmgMul: 1.10)
check(drift > 1.5, "hp 12% vs damage 10% per level: fights are \(String(format: "%.2f", drift))x longer at level 30")
check(abs(ttkAt(30, hpMul: 1.1, dmgMul: 1.1) - ttkAt(1, hpMul: 1.1, dmgMul: 1.1)) < 1e-9, "matched growth keeps time to kill constant")
check(abs(ttkAt(1, hpMul: 1.1, dmgMul: 1.1) - 5) < 1e-9, "level 1: 100 hp / 20 dps = 5 s")

if CommandLine.arguments.count > 2 && CommandLine.arguments[1] == "dump" {
    var s = "level,linear,poly,exp,lin_min,poly_min,exp_min,cum_poly_h\n"
    for l in 1...N {
        s += "\(l),\(lin.cost(l)),\(fit.cost(l)),\(expo.cost(l)),\(minutes(lin, level: l, base: 1, growth: g)),\(minutes(fit, level: l, base: 1, growth: g)),\(minutes(expo, level: l, base: 1, growth: g)),\(cumulativeMinutes(fit, toReach: l, base: 1, growth: g) / 60)\n"
    }
    try? s.write(toFile: CommandLine.arguments[2] + "/curves.csv", atomically: true, encoding: .utf8)
}
if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
