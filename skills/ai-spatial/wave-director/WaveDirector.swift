import Foundation

struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct EnemyType {
    var name: String
    var cost: Int            // budget points one enemy costs
    var minWave: Int         // first wave where it may appear
    var weight: Float        // relative chance among affordable types
    var groupSize: Int = 1   // spawned together (swarm units)
    var isBoss = false
}

struct SpawnEvent: Equatable { var time: Double; var type: String }

struct WaveDirector {
    var types: [EnemyType]
    var baseBudget: Double = 20          // wave 1 budget (starting guess)
    var growth: Double = 1.18            // geometric growth per wave (starting guess)
    var breatherEvery = 5                // wave 5, 10, ... are boss waves, the wave after is a breather
    var bossMultiplier: Double = 1.4
    var breatherMultiplier: Double = 0.6
    var waveDuration: Double = 30        // seconds over which spawns are spread
    var burstiness: Double = 0.6         // 0 = even spawning, 1 = strongly clumped

    func isBossWave(_ w: Int) -> Bool { w % breatherEvery == 0 }
    func isBreather(_ w: Int) -> Bool { w > 1 && (w - 1) % breatherEvery == 0 }

    /// Points to spend in wave `w` (1 based): geometric growth shaped by the pacing curve.
    func budget(wave w: Int) -> Double {
        var b = baseBudget * pow(growth, Double(w - 1))
        if isBossWave(w) { b *= bossMultiplier }
        if isBreather(w) { b *= breatherMultiplier }
        return b
    }

    /// Spend the budget on random affordable enemies. Boss waves start by buying one boss.
    func composition<G: RandomNumberGenerator>(wave w: Int, rng: inout G) -> [EnemyType] {
        var left = Int(budget(wave: w).rounded())
        var out: [EnemyType] = []
        let pool = types.filter { $0.minWave <= w && !$0.isBoss }
        if isBossWave(w), let boss = types.filter({ $0.isBoss && $0.minWave <= w }).max(by: { $0.cost < $1.cost }), boss.cost <= left {
            out.append(boss); left -= boss.cost
        }
        while true {
            let options = pool.filter { $0.cost * $0.groupSize <= left }
            if options.isEmpty { break }
            let total = options.reduce(Float(0)) { $0 + $1.weight }
            var r = Float.random(in: 0..<total, using: &rng)
            var pick = options[0]
            for o in options { r -= o.weight; if r < 0 { pick = o; break } }
            for _ in 0..<pick.groupSize { out.append(pick) }
            left -= pick.cost * pick.groupSize
        }
        return out
    }

    /// Turn a composition into timed spawns. Burstiness warps uniform times so enemies come in clumps with lulls between.
    func schedule<G: RandomNumberGenerator>(_ enemies: [EnemyType], rng: inout G) -> [SpawnEvent] {
        var events: [SpawnEvent] = []
        var order = enemies; order.shuffle(using: &rng)
        let bossFirst = order.sorted { ($0.isBoss ? 0 : 1) < ($1.isBoss ? 0 : 1) }
        for (i, e) in bossFirst.enumerated() {
            let u = (Double(i) + Double.random(in: 0..<1, using: &rng)) / Double(max(1, bossFirst.count))   // 0..1 sorted
            let warped = u - burstiness * sin(4 * .pi * u) / (4 * .pi)                                     // clumps at 3 points
            events.append(SpawnEvent(time: min(waveDuration, warped * waveDuration * 0.9), type: e.name))
        }
        return events.sorted { $0.time != $1.time ? $0.time < $1.time : $0.type < $1.type }
    }

    func cost(of events: [SpawnEvent]) -> Int { events.reduce(0) { sum, e in sum + (types.first { $0.name == e.type }?.cost ?? 0) } }
}

func defaultTypes() -> [EnemyType] {
    [EnemyType(name: "rat", cost: 1, minWave: 1, weight: 5, groupSize: 3),
     EnemyType(name: "grunt", cost: 3, minWave: 1, weight: 4),
     EnemyType(name: "archer", cost: 5, minWave: 3, weight: 2),
     EnemyType(name: "brute", cost: 12, minWave: 5, weight: 1.5),
     EnemyType(name: "mage", cost: 18, minWave: 8, weight: 1),
     EnemyType(name: "ogre boss", cost: 40, minWave: 5, weight: 0, isBoss: true),
     EnemyType(name: "dragon boss", cost: 150, minWave: 15, weight: 0, isBoss: true)]
}
