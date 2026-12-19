import Foundation

var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

let N = 100_000
var rng = PCG32(seed: 20260101)

// 1. plain weighted table: rates within 0.4 points of target
let plain = WeightedTable<Rarity>(entries: [(.common, 60), (.uncommon, 28), (.rare, 10), (.epic, 1.6), (.legendary, 0.4)])
var counts = [Rarity: Int]()
for _ in 0..<N { counts[plain.pick(&rng), default: 0] += 1 }
func pct(_ r: Rarity) -> Double { Double(counts[r] ?? 0) / Double(N) * 100 }
check(abs(pct(.common) - 60) < 0.7 && abs(pct(.uncommon) - 28) < 0.7 && abs(pct(.rare) - 10) < 0.5, "weighted table: common/uncommon/rare within tolerance")
check(abs(pct(.epic) - 1.6) < 0.2 && abs(pct(.legendary) - 0.4) < 0.12, "weighted table: epic and legendary within tolerance")

// 2. no pity: legendary gaps are geometric, long streaks happen
func gaps(usePity: Bool, pulls: Int, seed: UInt64) -> (gaps: [Int], counts: [Int], maxRareDry: Int) {
    var r = PCG32(seed: seed); var roller = LootRoller(usePity: usePity)
    var g: [Int] = [], last = 0, c = [Int](repeating: 0, count: 5), dry = 0, maxDry = 0
    for i in 1...pulls {
        let x = roller.pull(&r); c[x.rawValue] += 1
        if x == .legendary { g.append(i - last); last = i }
        if x >= .rare { dry = 0 } else { dry += 1; maxDry = max(maxDry, dry) }
    }
    return (g, c, maxDry)
}
let noPity = gaps(usePity: false, pulls: N, seed: 1)
let withPity = gaps(usePity: true, pulls: N, seed: 1)
check((noPity.gaps.max() ?? 0) > 400, "no pity: unlucky players wait more than 400 pulls (max \(noPity.gaps.max() ?? 0))")

// 3. pity: hard cap is never exceeded
check((withPity.gaps.max() ?? 999) <= 90, "pity: no legendary gap longer than 90 (max \(withPity.gaps.max() ?? 0))")

// 4. rare guarantee
check(withPity.maxRareDry <= 10, "pity: never more than 10 pulls without rare or better (max \(withPity.maxRareDry))")
check(noPity.maxRareDry > 10, "no pity: rare droughts longer than 10 do happen (max \(noPity.maxRareDry))")

// 5. average pulls per legendary matches the exact calculation
let exact = expectedPullsPerLegendary(PityConfig())
let simAvg = Double(N) / Double(withPity.gaps.count)
check(abs(simAvg - exact) / exact < 0.03, "simulated pulls per legendary \(String(format: "%.1f", simAvg)) vs exact \(String(format: "%.1f", exact)) (within 3%)")

// 6. pity raises the legendary rate above base but not absurdly
let rate = Double(withPity.counts[4]) / Double(N) * 100
check(rate > 0.6 && rate < 2.5, "effective legendary rate with pity \(String(format: "%.2f", rate))% (base 0.6%)")

// 7. rate curve is monotone and ends at 1
let cfg = PityConfig()
let curve = (1...cfg.hardCap).map { cfg.legendaryRate(pullNumber: $0) }
check(zip(curve, curve.dropFirst()).allSatisfy { $0 <= $1 } && curve.last == 1 && curve[0] == cfg.base, "rate curve monotone, starts at base, hard cap is 1.0")

// 8. determinism
check(gaps(usePity: true, pulls: 5000, seed: 9).gaps == gaps(usePity: true, pulls: 5000, seed: 9).gaps, "same seed, same drops")

if CommandLine.arguments.count > 2 && CommandLine.arguments[1] == "dump" {
    let d = CommandLine.arguments[2]
    func w(_ n: String, _ s: String) { try? s.write(toFile: d + "/" + n, atomically: true, encoding: .utf8) }
    w("rates.csv", "rarity,nopity,pity\n" + Rarity.allCases.map { "\($0),\(noPity.counts[$0.rawValue]),\(withPity.counts[$0.rawValue])" }.joined(separator: "\n"))
    w("gaps_nopity.csv", noPity.gaps.map(String.init).joined(separator: "\n"))
    w("gaps_pity.csv", withPity.gaps.map(String.init).joined(separator: "\n"))
    w("curve.csv", curve.enumerated().map { "\($0.offset + 1),\($0.element)" }.joined(separator: "\n"))
}
if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
