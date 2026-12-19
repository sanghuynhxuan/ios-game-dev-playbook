import Foundation

/// Response curve: maps a normalised input 0...1 to a score 0...1.
enum Curve {
    case linear(slope: Float, offset: Float)   // y = slope * x + offset
    case power(Float)                          // y = x^p  (p > 1: ignore small values; p < 1: react early)
    case inversePower(Float)                   // y = 1 - x^p
    case logistic(steepness: Float, mid: Float) // S curve centred at mid
    func eval(_ x: Float) -> Float {
        let x = min(1, max(0, x))
        let y: Float
        switch self {
        case .linear(let m, let b): y = m * x + b
        case .power(let p): y = pow(x, p)
        case .inversePower(let p): y = 1 - pow(x, p)
        case .logistic(let k, let mid): y = 1 / (1 + exp(-k * (x - mid)))
        }
        return min(1, max(0, y))
    }
}

struct Consideration<C> {
    var name: String
    var input: (C) -> Float      // already normalised to 0...1 by you
    var curve: Curve
}

struct UtilityAction<C> {
    var name: String
    var weight: Float = 1        // designer priority multiplier (emergency actions use > 1)
    var considerations: [Consideration<C>]

    /// Product of all curve outputs, with the "compensation factor" so actions with many considerations
    /// are not punished just for having more multiplications.
    func score(_ ctx: C) -> Float {
        guard !considerations.isEmpty else { return 0 }
        var s: Float = 1
        for c in considerations {
            s *= c.curve.eval(c.input(ctx))
            if s == 0 { return 0 }                      // a veto: one consideration at 0 kills the action
        }
        let n = Float(considerations.count)
        let mod = 1 - 1 / n
        s += (1 - s) * mod * s                          // compensation
        return s * weight
    }
}

struct UtilityBrain<C> {
    var actions: [UtilityAction<C>]
    /// The running action gets its score multiplied by (1 + momentum). 0 disables.
    var momentum: Float = 0.15
    /// Do not switch for at least this long after the last switch (seconds).
    var minCommit: Double = 0.5
    private(set) var current = -1
    private var lastSwitch = -Double.infinity
    private(set) var switches = 0

    init(actions: [UtilityAction<C>], momentum: Float = 0.15, minCommit: Double = 0.5) {
        self.actions = actions; self.momentum = momentum; self.minCommit = minCommit
    }

    func scores(_ ctx: C) -> [Float] { actions.map { $0.score(ctx) } }

    /// Returns the index of the chosen action. Ties go to the lower index (deterministic).
    mutating func choose(_ ctx: C, time: Double) -> Int {
        var s = scores(ctx)
        if current >= 0 { s[current] *= 1 + momentum }
        var best = 0
        for i in 1..<s.count where s[i] > s[best] { best = i }
        if current < 0 { current = best; lastSwitch = time; return best }
        if best != current && time - lastSwitch >= minCommit {
            current = best; lastSwitch = time; switches += 1
        }
        return current
    }

    /// Pick randomly among the top `k` scores, weighted by score. Gives variety without nonsense choices.
    func chooseWeightedTop<G: RandomNumberGenerator>(_ ctx: C, top k: Int, rng: inout G) -> Int {
        let s = scores(ctx)
        let order = s.indices.sorted { s[$0] != s[$1] ? s[$0] > s[$1] : $0 < $1 }.prefix(k)
        let total = order.reduce(Float(0)) { $0 + s[$1] }
        if total <= 0 { return order.first! }
        var r = Float.random(in: 0..<total, using: &rng)
        for i in order { r -= s[i]; if r < 0 { return i } }
        return order.last!
    }
}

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

// MARK: example: a survivor with health, enemy distance, ammo

struct Survivor { var health: Float = 1; var enemyDist: Float = 1; var ammo: Float = 1 }   // all 0...1, distance 1 = far

func makeSurvivorActions() -> [UtilityAction<Survivor>] {
    typealias S = Survivor
    return [
        UtilityAction(name: "shoot", considerations: [
            Consideration(name: "enemyNear", input: { 1 - $0.enemyDist }, curve: .power(0.7)),
            Consideration(name: "hasAmmo", input: { $0.ammo }, curve: .logistic(steepness: 12, mid: 0.15))]),
        UtilityAction(name: "heal", considerations: [
            Consideration(name: "hurt", input: { 1 - $0.health }, curve: .power(2)),
            Consideration(name: "safe", input: { $0.enemyDist }, curve: .linear(slope: 1, offset: 0.2))]),
        UtilityAction(name: "flee", considerations: [
            Consideration(name: "hurt", input: { 1 - $0.health }, curve: .logistic(steepness: 10, mid: 0.6)),
            Consideration(name: "enemyNear", input: { 1 - $0.enemyDist }, curve: .linear(slope: 1, offset: 0)),
            Consideration(name: "noAmmo", input: { $0.ammo }, curve: .inversePower(1))]),
        UtilityAction(name: "wander", weight: 0.25, considerations: [Consideration(name: "always", input: { _ in 1 }, curve: .linear(slope: 0, offset: 0.5))]),
    ]
}
