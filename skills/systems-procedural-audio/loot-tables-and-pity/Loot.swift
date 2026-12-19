import Foundation

struct PCG32: RandomNumberGenerator {
    private var state: UInt64 = 0, inc: UInt64 = 0
    init(seed: UInt64, stream: UInt64 = 54) { inc = (stream << 1) | 1; _ = nextU32(); state &+= seed; _ = nextU32() }
    mutating func nextU32() -> UInt32 {
        let old = state; state = old &* 6364136223846793005 &+ inc
        let x = UInt32(truncatingIfNeeded: ((old >> 18) ^ old) >> 27), r = UInt32(truncatingIfNeeded: old >> 59)
        return (x >> r) | (x << ((~r &+ 1) & 31))
    }
    mutating func next() -> UInt64 { (UInt64(nextU32()) << 32) | UInt64(nextU32()) }
    mutating func unit() -> Double { Double(next() >> 11) * (1.0 / 9007199254740992.0) }
}

enum Rarity: Int, CaseIterable, Comparable {
    case common, uncommon, rare, epic, legendary
    static func < (a: Rarity, b: Rarity) -> Bool { a.rawValue < b.rawValue }
}

/// Weighted pick. Weights need not sum to 1. Uses cumulative sums, O(n), fine for tables under ~100 rows.
struct WeightedTable<T> {
    let entries: [(item: T, weight: Double)]
    var total: Double { entries.reduce(0) { $0 + $1.weight } }
    func pick(_ rng: inout PCG32) -> T {
        var roll = rng.unit() * total
        for e in entries { roll -= e.weight; if roll < 0 { return e.item } }
        return entries[entries.count - 1].item      // float edge case
    }
}

struct PityConfig {
    var base = 0.006          // legendary rate before soft pity
    var softStart = 74        // first pull number with a raised rate
    var softStep = 0.06       // added rate per pull past softStart
    var hardCap = 90          // this pull number is a guaranteed legendary
    var rareEvery = 10        // at least a rare after this many pulls without rare or better
    func legendaryRate(pullNumber k: Int) -> Double {
        if k >= hardCap { return 1 }
        if k >= softStart { return min(1, base + softStep * Double(k - softStart + 1)) }
        return base
    }
}

struct LootRoller {
    var cfg: PityConfig
    var usePity = true
    // rates for the non-legendary part, as plain weights
    let lower = WeightedTable<Rarity>(entries: [(.common, 600), (.uncommon, 280), (.rare, 100), (.epic, 20)])
    let rarePlus = WeightedTable<Rarity>(entries: [(.rare, 100), (.epic, 20)])
    var sinceLegendary = 0      // misses since last legendary
    var sinceRarePlus = 0

    init(cfg: PityConfig = PityConfig(), usePity: Bool = true) { self.cfg = cfg; self.usePity = usePity }

    mutating func pull(_ rng: inout PCG32) -> Rarity {
        let k = sinceLegendary + 1
        let rate = usePity ? cfg.legendaryRate(pullNumber: k) : cfg.base
        if rng.unit() < rate { sinceLegendary = 0; sinceRarePlus = 0; return .legendary }
        sinceLegendary += 1
        var r = lower.pick(&rng)
        if usePity && r < .rare && sinceRarePlus + 1 >= cfg.rareEvery { r = rarePlus.pick(&rng) }
        sinceRarePlus = r >= .rare ? 0 : sinceRarePlus + 1
        return r
    }
}

/// Exact expected pulls per legendary under the pity curve (no simulation needed).
func expectedPullsPerLegendary(_ cfg: PityConfig) -> Double {
    var survive = 1.0, e = 0.0
    for k in 1...cfg.hardCap { e += survive; survive *= 1 - cfg.legendaryRate(pullNumber: k) }
    return e
}
