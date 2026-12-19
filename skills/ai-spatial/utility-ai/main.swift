import Foundation
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); failures += 1 } }
func near(_ a: Float, _ b: Float, _ e: Float = 1e-4) -> Bool { abs(a - b) < e }

/// Two actions whose raw scores cross near t = 0.5 while the input is noisy.
struct Duel { var x: Float }
func duelActions() -> [UtilityAction<Duel>] {
    [UtilityAction(name: "A", considerations: [Consideration(name: "x", input: { $0.x }, curve: .linear(slope: 1, offset: 0))]),
     UtilityAction(name: "B", considerations: [Consideration(name: "x", input: { $0.x }, curve: .linear(slope: -1, offset: 1))])]
}
func noisySwitches(momentum: Float, minCommit: Double, seed: UInt64) -> Int {
    var brain = UtilityBrain(actions: duelActions(), momentum: momentum, minCommit: minCommit)
    var rng = SplitMix64(seed: seed)
    for i in 0..<600 {
        let x = 0.5 + Float.random(in: -0.04...0.04, using: &rng)       // hovering at the crossover
        _ = brain.choose(Duel(x: x), time: Double(i) * 0.1)
    }
    return brain.switches
}

if CommandLine.arguments.contains("--dump") {
    let curves: [(String, Curve)] = [("linear", .linear(slope: 1, offset: 0)), ("power 2", .power(2)), ("power 0.5", .power(0.5)), ("inverse", .inversePower(1)), ("logistic k10 mid0.6", .logistic(steepness: 10, mid: 0.6))]
    for (n, c) in curves { print("curve \(n)|" + (0...50).map { String(format: "%.4f", c.eval(Float($0) / 50)) }.joined(separator: " ")) }
    for (label, mom, commit) in [("no hysteresis", Float(0), 0.0), ("momentum 0.25 + commit 1 s", Float(0.25), 1.0)] {
        var brain = UtilityBrain(actions: duelActions(), momentum: mom, minCommit: commit); var rng = SplitMix64(seed: 3)
        var xs: [String] = [], cs: [String] = []
        for i in 0..<300 {
            let x = 0.5 + Float.random(in: -0.04...0.04, using: &rng)
            cs.append(String(brain.choose(Duel(x: x), time: Double(i) * 0.1))); xs.append(String(format: "%.3f", x))
        }
        print("run \(label)|\(brain.switches)|" + xs.joined(separator: " ") + "|" + cs.joined(separator: " "))
    }
    exit(0)
}

// 1 curves
check(near(Curve.linear(slope: 1, offset: 0).eval(0.3), 0.3) && near(Curve.power(2).eval(0.5), 0.25) && near(Curve.inversePower(1).eval(0.25), 0.75), "linear, power and inverse curves give expected values")
let lg = Curve.logistic(steepness: 10, mid: 0.5)
check(near(lg.eval(0.5), 0.5) && lg.eval(0.1) < 0.05 && lg.eval(0.9) > 0.95, "logistic is 0.5 at mid and saturates")
check(Curve.linear(slope: 5, offset: 0).eval(1) == 1 && Curve.linear(slope: -5, offset: 0).eval(1) == 0 && Curve.power(2).eval(7) == 1, "outputs and inputs are clamped to 0...1")
// 2 score is product with veto
do {
    let a = UtilityAction<Duel>(name: "t", considerations: [Consideration(name: "a", input: { _ in 0.5 }, curve: .linear(slope: 1, offset: 0)), Consideration(name: "b", input: { _ in 0 }, curve: .linear(slope: 1, offset: 0))])
    check(a.score(Duel(x: 0)) == 0, "a zero consideration vetoes the action")
}
// 3 compensation: two 0.5 considerations score higher than plain product 0.25
do {
    let c = Consideration<Duel>(name: "h", input: { _ in 0.5 }, curve: .linear(slope: 1, offset: 0))
    let a = UtilityAction<Duel>(name: "t", considerations: [c, c])
    let s = a.score(Duel(x: 0))
    check(s > 0.25 && s < 0.5, "compensation lifts 0.5 x 0.5 above 0.25 (got \(s))")
    check(near(UtilityAction<Duel>(name: "o", considerations: [c]).score(Duel(x: 0)), 0.5), "single consideration is not changed by compensation")
}
// 4 weight scales
do {
    var a = makeSurvivorActions()[0]; let s0 = a.score(Survivor(health: 1, enemyDist: 0.2, ammo: 1)); a.weight = 2
    check(near(a.score(Survivor(health: 1, enemyDist: 0.2, ammo: 1)), 2 * s0), "weight multiplies the score")
}
// 5 survivor picks sensible actions
do {
    let brain = UtilityBrain(actions: makeSurvivorActions(), momentum: 0, minCommit: 0)
    func pick(_ s: Survivor) -> String { var b = brain; return b.actions[b.choose(s, time: 0)].name }
    check(pick(Survivor(health: 1, enemyDist: 0.2, ammo: 1)) == "shoot", "healthy, enemy close, ammo: shoot")
    check(pick(Survivor(health: 0.3, enemyDist: 1.0, ammo: 1)) == "heal", "hurt and nobody near: heal")
    check(pick(Survivor(health: 0.15, enemyDist: 0.15, ammo: 0.0)) == "flee", "hurt, enemy close, no ammo: flee")
    check(pick(Survivor(health: 1, enemyDist: 1.0, ammo: 1)) == "wander", "nothing to do: wander")
}
// 6 hysteresis removes flip flopping
do {
    let raw = noisySwitches(momentum: 0, minCommit: 0, seed: 1)
    let mom = noisySwitches(momentum: 0.25, minCommit: 0, seed: 1)
    let both = noisySwitches(momentum: 0.25, minCommit: 1.0, seed: 1)
    check(raw > 100, "without hysteresis the agent flips constantly (\(raw) switches in 60 s)")
    check(mom < raw / 3, "momentum alone cuts switches (\(raw) -> \(mom))")
    check(both <= mom && both < 40, "momentum plus min commit time is calm (\(both) switches)")
}
// 7 hysteresis still lets a real change through
do {
    var brain = UtilityBrain(actions: duelActions(), momentum: 0.15, minCommit: 0.5)
    check(brain.choose(Duel(x: 0.1), time: 0) == 1, "starts on B when x is low")
    check(brain.choose(Duel(x: 0.95), time: 1.0) == 0, "a big change switches to A after the commit time")
}
// 8 min commit blocks fast switch
do {
    var brain = UtilityBrain(actions: duelActions(), momentum: 0, minCommit: 1.0)
    _ = brain.choose(Duel(x: 0.1), time: 0)
    check(brain.choose(Duel(x: 0.95), time: 0.3) == 1 && brain.choose(Duel(x: 0.95), time: 1.1) == 0, "no switch before minCommit, switch after")
}
// 9 ties are deterministic
do {
    var b = UtilityBrain(actions: duelActions(), momentum: 0, minCommit: 0)
    check(b.choose(Duel(x: 0.5), time: 0) == 0, "exact tie goes to the lower index")
}
// 10 weighted top-k is seeded and respects k
do {
    let brain = UtilityBrain(actions: makeSurvivorActions())
    let s = Survivor(health: 1, enemyDist: 0.2, ammo: 1)
    var r1 = SplitMix64(seed: 5), r2 = SplitMix64(seed: 5)
    let a = (0..<50).map { _ in brain.chooseWeightedTop(s, top: 2, rng: &r1) }, b = (0..<50).map { _ in brain.chooseWeightedTop(s, top: 2, rng: &r2) }
    let ranked = brain.scores(s).enumerated().sorted { $0.element > $1.element }.map { $0.offset }
    check(a == b && Set(a).isSubset(of: Set(ranked.prefix(2))) && Set(a).count == 2, "weighted top 2 is repeatable and only picks the two best")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
