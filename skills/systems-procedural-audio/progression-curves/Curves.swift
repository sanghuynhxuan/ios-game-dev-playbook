import Foundation

/// XP cost to go from level l to l+1 (l starts at 1).
enum Curve {
    case linear(a: Double)                    // a * l
    case poly(k: Double, p: Double)           // k * l^p
    case exp(k: Double, g: Double)            // k * g^(l-1)

    func cost(_ l: Int) -> Double {
        let x = Double(l)
        switch self {
        case .linear(let a): return a * x
        case .poly(let k, let p): return k * pow(x, p)
        case .exp(let k, let g): return k * pow(g, x - 1)
        }
    }
    /// Total XP needed to reach `level` from level 1.
    func total(toReach level: Int) -> Double { level <= 1 ? 0 : (1..<level).reduce(0) { $0 + cost($1) } }

    /// Level reached with `xp` total (binary search on the monotone cumulative curve).
    func level(forXP xp: Double, maxLevel: Int = 200) -> Int {
        var lo = 1, hi = maxLevel
        while lo < hi { let mid = (lo + hi + 1) / 2; if total(toReach: mid) <= xp { lo = mid } else { hi = mid - 1 } }
        return lo
    }
}

/// XP per minute a player earns at level l: content gets richer as you advance.
func earnRate(level l: Int, base: Double, growth g: Double) -> Double { base * (1 + g * Double(l - 1)) }

/// Minutes spent on level l (not cumulative).
func minutes(_ c: Curve, level l: Int, base: Double, growth g: Double) -> Double {
    c.cost(l) / earnRate(level: l, base: base, growth: g)
}

func cumulativeMinutes(_ c: Curve, toReach level: Int, base: Double, growth g: Double) -> Double {
    level <= 1 ? 0 : (1..<level).reduce(0) { $0 + minutes(c, level: $1, base: base, growth: g) }
}

/// Closed form: find k and p so level 1 takes m1 minutes and level n takes mN minutes.
/// minutes(l) = k * l^p / (1 + g(l-1)) with earn base 1 => p = ln(mN (1+g(n-1)) / m1) / ln n, k = m1.
func fitPoly(m1: Double, mN: Double, n: Int, growth g: Double) -> Curve {
    let p = log(mN * (1 + g * Double(n - 1)) / m1) / log(Double(n))
    return .poly(k: m1, p: p)          // earn base 1 xp per minute
}

/// Stat scaling: value at level l with a per level multiplier.
func stat(base: Double, perLevel m: Double, level l: Int) -> Double { base * pow(m, Double(l - 1)) }

/// Time to kill (seconds) = enemy hp / player dps.
func ttk(enemyHP: Double, playerDPS: Double) -> Double { enemyHP / playerDPS }
