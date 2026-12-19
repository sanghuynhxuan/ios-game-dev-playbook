import Foundation
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); failures += 1 } }
let dir = WaveDirector(types: defaultTypes())
func cost(_ d: WaveDirector, _ e: [EnemyType]) -> Int { e.reduce(0) { $0 + $1.cost } }

if CommandLine.arguments.contains("--dump") {
    var rng = SplitMix64(seed: 11)
    for w in 1...30 {
        let c = dir.composition(wave: w, rng: &rng)
        var counts: [String: Int] = [:]; for e in c { counts[e.name, default: 0] += 1 }
        print("wave \(w) \(dir.budget(wave: w)) " + dir.types.map { "\(counts[$0.name] ?? 0)" }.joined(separator: ","))
    }
    print("types " + dir.types.map { "\($0.name.replacingOccurrences(of: " ", with: "_")):\($0.cost)" }.joined(separator: " "))
    exit(0)
}

// 1 budget is never exceeded and is almost fully spent
do {
    var bad = 0
    for seed in 0..<200 { var rng = SplitMix64(seed: UInt64(seed)); for w in [1, 2, 5, 6, 10, 17, 25] {
        let c = dir.composition(wave: w, rng: &rng); let b = Int(dir.budget(wave: w).rounded()); let spent = cost(dir, c)
        let minCost = dir.types.filter { $0.minWave <= w && !$0.isBoss }.map { $0.cost * $0.groupSize }.min()!
        if spent > b || b - spent >= minCost { bad += 1 }
    } }
    check(bad == 0, "spent <= budget and the leftover is smaller than the cheapest enemy (violations \(bad))")
}
// 2 determinism and variety
do {
    var r1 = SplitMix64(seed: 5), r2 = SplitMix64(seed: 5), r3 = SplitMix64(seed: 6)
    let a = dir.composition(wave: 12, rng: &r1).map { $0.name }, b = dir.composition(wave: 12, rng: &r2).map { $0.name }, c = dir.composition(wave: 12, rng: &r3).map { $0.name }
    check(a == b && a != c, "same seed repeats, another seed differs")
}
// 3 minWave respected
do {
    var rng = SplitMix64(seed: 1); var leaked = 0
    for w in 1...12 { for _ in 0..<50 { for e in dir.composition(wave: w, rng: &rng) where e.minWave > w { leaked += 1 } } }
    check(leaked == 0, "no enemy appears before its minWave")
    let early = Set(dir.composition(wave: 1, rng: &rng).map { $0.name }); check(early.isSubset(of: ["rat", "grunt"]), "wave 1 only has rats and grunts: \(early)")
}
// 4 boss waves
do {
    var rng = SplitMix64(seed: 2)
    check(dir.composition(wave: 5, rng: &rng).contains { $0.name == "ogre boss" } && dir.composition(wave: 10, rng: &rng).contains { $0.isBoss }, "waves 5 and 10 contain a boss")
    check(!dir.composition(wave: 7, rng: &rng).contains { $0.isBoss }, "ordinary waves do not")
    check(dir.composition(wave: 15, rng: &rng).contains { $0.name == "dragon boss" }, "wave 15 buys the strongest unlocked boss")
}
// 5 pacing: breather smaller than the boss wave before it, trend rises
do {
    check(dir.budget(wave: 6) < dir.budget(wave: 5) * 0.8, "wave 6 (breather) budget is well below wave 5 (\(dir.budget(wave: 6)) vs \(dir.budget(wave: 5)))")
    check(dir.budget(wave: 7) > dir.budget(wave: 6), "difficulty resumes after the breather")
    var up = true; for w in stride(from: 2, through: 30, by: 5) where dir.budget(wave: w + 5) <= dir.budget(wave: w) { up = false }
    check(up, "budget trend rises every 5 waves")
    check(abs(dir.budget(wave: 1) - 20) < 1e-9 && abs(dir.budget(wave: 3) - 20 * 1.18 * 1.18) < 1e-6, "geometric growth formula holds")
}
// 6 schedule sorted, in range
do {
    var rng = SplitMix64(seed: 3); let c = dir.composition(wave: 10, rng: &rng); let ev = dir.schedule(c, rng: &rng)
    check(ev.count == c.count, "one spawn event per enemy")
    check(zip(ev, ev.dropFirst()).allSatisfy { $0.time <= $1.time } && ev.allSatisfy { $0.time >= 0 && $0.time <= dir.waveDuration }, "spawn times sorted and inside the wave duration")
    check(dir.cost(of: ev) == cost(dir, c), "scheduling does not change the total cost")
}
// 7 burstiness creates clumps
do {
    func clumpiness(_ b: Double) -> Double {
        var d = dir; d.burstiness = b; var rng = SplitMix64(seed: 9)
        let ev = d.schedule([EnemyType](repeating: dir.types[1], count: 300), rng: &rng).map { $0.time }
        var bins = [Int](repeating: 0, count: 30); for t in ev { bins[min(29, Int(t))] += 1 }
        let mean = Double(ev.count) / 30; return (bins.reduce(0.0) { $0 + pow(Double($1) - mean, 2) } / 30).squareRoot() / mean
    }
    check(clumpiness(0.8) > clumpiness(0) * 1.5, "burstiness raises the variation of spawns per second (\(clumpiness(0)) -> \(clumpiness(0.8)))")
}
// 8 statistics: weights followed
do {
    var rng = SplitMix64(seed: 4); var counts: [String: Int] = [:]
    for _ in 0..<400 { for e in dir.composition(wave: 9, rng: &rng) { counts[e.name, default: 0] += e.cost } }
    let total = Double(counts.values.reduce(0, +))
    check(counts["rat"]! > 0 && counts["mage"]! > 0 && Double(counts["grunt"]!) / total > 0.05, "all unlocked types show up over 400 waves")
}
// 9 tiny budget
do {
    var d = dir; d.baseBudget = 0.5; var rng = SplitMix64(seed: 1)
    check(d.composition(wave: 1, rng: &rng).isEmpty, "a budget below the cheapest enemy spawns nothing")
}
// 10 group sizes
do {
    var rng = SplitMix64(seed: 8); let c = dir.composition(wave: 4, rng: &rng)
    check(c.filter { $0.name == "rat" }.count % 3 == 0, "swarm units come in groups of 3")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
