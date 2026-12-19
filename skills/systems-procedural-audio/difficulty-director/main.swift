import Foundation
var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
func mean(_ a: ArraySlice<Double>) -> Double { a.reduce(0, +) / Double(a.count) }
let N = 150
let skills: [(String, Double)] = [("novice", 0.15), ("average", 0.5), ("expert", 0.9)]
var runs: [String: (levels: [Double], stress: [Double])] = [:]
for (name, s) in skills { runs[name] = simulate(skill: s, encounters: N, seed: 7) }

for (name, s) in skills {
    let r = runs[name]!
    let eq = min(1.3, max(0.7, equilibrium(skill: s)))
    let tail = mean(r.levels[100...]), tailStress = mean(r.stress[100...])
    print("\(name): equilibrium \(String(format: "%.2f", eq)), final level \(String(format: "%.2f", tail)), stress \(String(format: "%.2f", tailStress))")
    check(abs(tail - eq) < 0.08, "\(name): level settles near the equilibrium \(String(format: "%.2f", eq)) (got \(String(format: "%.2f", tail)))")
}
check(mean(runs["novice"]!.levels[100...]) < mean(runs["average"]!.levels[100...]) && mean(runs["average"]!.levels[100...]) < mean(runs["expert"]!.levels[100...]), "better players end up on harder levels")
check(runs["expert"]!.levels.max()! <= 1.3 + 1e-12 && runs["novice"]!.levels.min()! >= 0.7 - 1e-12, "levels never leave the 0.7 to 1.3 rails")
check(abs(mean(runs["expert"]!.levels[100...]) - 1.3) < 0.01, "expert hits the cap and stays there (no runaway)")
check(mean(runs["average"]!.stress[100...]) > 0.4 && mean(runs["average"]!.stress[100...]) < 0.6, "average player's stress is held near the 0.5 target")

// step limits
var maxUp = 0.0, maxDown = 0.0
for (_, r) in runs { var prev = 1.0; for l in r.levels { maxUp = max(maxUp, l - prev); maxDown = max(maxDown, prev - l); prev = l } }
check(maxUp <= 0.03 + 1e-12 && maxDown <= 0.05 + 1e-12, "step limits respected (max up \(String(format: "%.3f", maxUp)), max down \(String(format: "%.3f", maxDown)))")

// death streak rubber band
var d = Director()
let lose = EncounterResult(hpLostFraction: 1.0, died: true)
var levels: [Double] = []
for _ in 0..<5 { levels.append(d.encounterFinished(lose)) }
check(levels.last! < 1.0 - 0.15, "five deaths in a row ease the game by at least 0.15 (now \(String(format: "%.2f", levels.last!)))")
// a bad streak recovers upward slowly once the player wins easily
let easy = EncounterResult(hpLostFraction: 0.1, died: false)
var before = d.level; for _ in 0..<30 { _ = d.encounterFinished(easy) }
check(d.level > before, "after easy wins difficulty climbs back (\(String(format: "%.2f", before)) to \(String(format: "%.2f", d.level)))")

// dead zone: stress on target leaves the level alone
var calm = Director(); for _ in 0..<10 { _ = calm.encounterFinished(EncounterResult(hpLostFraction: 0.5, died: false)) }
check(calm.level == 1.0, "stress at target changes nothing (no jitter)")

// "never visible cheating": the knobs struct cannot express it
let k = Director().knobs
check(k.enemyDamageMultiplier == 1.0 && k.playerHitChance == 1.0, "knobs: enemy damage and player hit chance are constants")
var hard = Director(); for _ in 0..<60 { _ = hard.encounterFinished(easy) }
check(hard.knobs.spawnMultiplier > 1.2 && hard.knobs.breatherSeconds < 5 && hard.knobs.healthDropChance < 0.2, "hard level: more enemies, shorter breathers, fewer heals")
var soft = Director(); for _ in 0..<20 { _ = soft.encounterFinished(lose) }
check(soft.knobs.spawnMultiplier < 0.8 && soft.knobs.healthDropChance > 0.2 && soft.knobs.healthDropChance <= 0.5, "easy level: fewer enemies, more heals (heal chance capped at 0.5)")

check(simulate(skill: 0.5, encounters: 50, seed: 3).levels == simulate(skill: 0.5, encounters: 50, seed: 3).levels, "same seed gives same trajectory")

if CommandLine.arguments.count > 2 && CommandLine.arguments[1] == "dump" {
    var s = "n,novice_level,average_level,expert_level,novice_stress,average_stress,expert_stress\n"
    for i in 0..<N { s += "\(i + 1)," + ["novice", "average", "expert"].map { String(runs[$0]!.levels[i]) }.joined(separator: ",") + "," + ["novice", "average", "expert"].map { String(runs[$0]!.stress[i]) }.joined(separator: ",") + "\n" }
    try? s.write(toFile: CommandLine.arguments[2] + "/director.csv", atomically: true, encoding: .utf8)
}
if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
