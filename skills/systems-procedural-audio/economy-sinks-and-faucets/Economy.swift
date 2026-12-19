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
    mutating func normal() -> Double { sqrt(-2 * log(max(unit(), 1e-12))) * cos(2 * .pi * unit()) }
}

struct Params {
    var players = 500
    var days = 150
    var dailyEarn = 100.0         // faucet: quests and drops per unit of play intensity
    var loginBonus = 20.0         // faucet: flat daily reward
    var repairShare = 0.15        // sink: fraction of earnings spent on repair
    var consumables = 15.0        // sink: per unit intensity per day
    var upgradeBase = 500.0       // sink: first upgrade cost
    var upgradeGrowth = 1.03      // each upgrade costs 3% more
    var maxUpgrades = 60          // finite sink: content runs out
    var upkeepRate = 0.0          // sink: daily storage fee as a fraction of balance, may be steered
    var controller = false        // steer upkeepRate to hold target mean balance
    var targetMean = 3000.0
}

struct Ledger { var faucet = 0.0, sink = 0.0, opening = 0.0 }

struct SimResult {
    var meanBalance: [Double] = []
    var fee: [Double] = []
    var dayFaucet: [Double] = []
    var daySink: [Double] = []
    var ledger = Ledger()
    var endSum = 0.0
}

func simulate(_ p: Params, seed: UInt64) -> SimResult {
    var rng = PCG32(seed: seed)
    let intensity = (0..<p.players).map { _ in exp(0.5 * rng.normal()) }     // lognormal: a few heavy players
    var bal = [Double](repeating: 100, count: p.players)                    // starting gold
    var upgrades = [Int](repeating: 0, count: p.players)
    var res = SimResult()
    res.ledger.opening = bal.reduce(0, +)
    var fee = p.upkeepRate
    for _ in 0..<p.days {
        let f0 = res.ledger.faucet, s0 = res.ledger.sink
        for i in 0..<p.players {
            let earn = p.dailyEarn * intensity[i] * (0.8 + 0.4 * rng.unit()) + p.loginBonus
            res.ledger.faucet += earn
            var spend = earn * p.repairShare + min(bal[i], p.consumables * intensity[i])
            bal[i] += earn
            spend += fee * bal[i]
            let upCost = p.upgradeBase * pow(p.upgradeGrowth, Double(upgrades[i]))
            if upgrades[i] < p.maxUpgrades && bal[i] - spend >= upCost { spend += upCost; upgrades[i] += 1 }
            spend = min(spend, bal[i])                                     // cannot spend what you lack
            bal[i] -= spend
            res.ledger.sink += spend
        }
        let mean = bal.reduce(0, +) / Double(p.players)
        res.meanBalance.append(mean)
        res.fee.append(fee)
        res.dayFaucet.append(res.ledger.faucet - f0)
        res.daySink.append(res.ledger.sink - s0)
        if p.controller { fee = min(0.1, max(0, fee + 0.003 * (mean - p.targetMean) / p.targetMean)) }
    }
    res.endSum = bal.reduce(0, +)
    return res
}

enum Health { case inflating, deflating, stable }

/// Sinks divided by faucets over the last `window` days. 1.0 means money in equals money out.
func sinkRatio(_ r: SimResult, window: Int = 30) -> Double {
    r.daySink.suffix(window).reduce(0, +) / max(1e-9, r.dayFaucet.suffix(window).reduce(0, +))
}

/// Flow based health check. Flow is more robust than watching the balance, because balances lag.
/// inflating: sinks remove under 85 percent of what faucets create.
/// deflating: players are broke (mean balance under 20 days of average income can mean no choices).
func health(_ r: SimResult, window: Int = 30) -> Health {
    let ratio = sinkRatio(r, window: window)
    if ratio < 0.85 { return .inflating }
    let income = r.dayFaucet.suffix(window).reduce(0, +) / Double(window)
    let perPlayerIncome = income / Double(max(1, r.meanBalance.count > 0 ? 500 : 1))
    if (r.meanBalance.last ?? 0) < 0.2 * perPlayerIncome { return .deflating }
    return .stable
}
