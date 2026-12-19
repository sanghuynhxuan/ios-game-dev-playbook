import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

// 1. volume (area) preserved for any amount
var worst = 0.0
var s = SquashSpring()
for i in -50...60 {
    s.amount = Double(i) / 100
    worst = max(worst, abs(s.scaleAlong * s.scaleAcross - 1))
}
check(worst < 1e-12, "scaleAlong * scaleAcross == 1 for every amount")

// 2. impact: squash first, then overshoot to stretch, then settle
var sq = SquashSpring()
sq.snap(to: impactSquash(speed: 12, refSpeed: 12))
check(abs(sq.amount + 0.45) < 1e-12, "a full-speed impact squashes by 45%")
var minA = 0.0, maxA = 0.0, tSettle = -1.0
for i in 1...240 {
    sq.step(dt: 1.0 / 60)
    minA = min(minA, sq.amount); maxA = max(maxA, sq.amount)
    if tSettle < 0, abs(sq.amount) < 0.01, abs(sq.velocity) < 0.1 { tSettle = Double(i) / 60 }
}
check(maxA > 0.05, "after the squash it overshoots into a stretch (wobble)")
check(tSettle > 0 && tSettle < 1.0, "it settles to rest in under 1 s")
check(abs(sq.amount) < 1e-3, "rest shape is restored after 4 s")

// 3. critical damping never overshoots
var cd = SquashSpring(); cd.dampingRatio = 1.0
cd.snap(to: -0.4)
var over = false
for _ in 0..<300 { cd.step(dt: 1.0 / 60); if cd.amount > 1e-6 { over = true } }
check(!over, "dampingRatio 1.0 returns without overshoot")

// 4. different frame rates agree
func settle(dt: Double) -> Double {
    var t = SquashSpring(); t.snap(to: -0.4)
    let n = Int((0.3 / dt).rounded())
    for _ in 0..<n { t.step(dt: dt) }
    return t.amount
}
check(abs(settle(dt: 1.0 / 60) - settle(dt: 1.0 / 144)) < 0.01, "amount at 0.3 s agrees between 60 and 144 Hz")

// 5. velocity stretch target
check(stretchTarget(speed: 0, maxSpeed: 10) == 0, "no stretch at rest")
check(abs(stretchTarget(speed: 5, maxSpeed: 10) - 0.175) < 1e-12, "half speed is half the max stretch")
check(stretchTarget(speed: 99, maxSpeed: 10) == 0.35, "stretch is capped")

// 6. spring chases a moving target and clamps
var st = SquashSpring()
for _ in 0..<120 { st.step(dt: 1.0 / 60, target: 0.35) }
check(abs(st.amount - 0.35) < 0.01, "spring converges to the stretch target")
var cl = SquashSpring(); cl.snap(to: -5)
check(cl.amount == -0.5, "snap clamps to minAmount")
var cl2 = SquashSpring(); cl2.kick(500)
for _ in 0..<30 { cl2.step(dt: 1.0 / 60) }
check(cl2.amount <= 0.6 + 1e-12, "a huge kick is clamped to maxAmount")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
