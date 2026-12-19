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
    mutating func below(_ n: Int) -> Int { let b = UInt32(n), t = (0 &- b) % b; while true { let r = nextU32(); if r >= t { return Int(r % b) } } }
    mutating func unit() -> Double { Double(next() >> 11) * (1.0 / 9007199254740992.0) }
}

/// Tiles: 0 water, 1 sand, 2 grass, 3 forest, 4 rock. Neighbours must be equal or one step apart.
let tileCount = 5
let weights: [Double] = [3, 2, 4, 3, 1]
typealias Rules = [[Bool]]            // rules[a][b] true if a may sit next to b
func defaultRules() -> Rules { (0..<tileCount).map { a in (0..<tileCount).map { b in abs(a - b) <= 1 } } }

struct Wfc {
    let w: Int, h: Int, rules: Rules
    var domains: [UInt32]             // bitmask of still possible tiles per cell
    var backtracks = 0
    init(w: Int, h: Int, rules: Rules) { self.w = w; self.h = h; self.rules = rules; domains = Array(repeating: (1 << UInt32(rules.count)) - 1, count: w * h) }

    func neighbours(_ i: Int) -> [Int] {
        let x = i % w, y = i / w; var n: [Int] = []
        if x > 0 { n.append(i - 1) }; if x < w - 1 { n.append(i + 1) }
        if y > 0 { n.append(i - w) }; if y < h - 1 { n.append(i + w) }
        return n
    }
    func allowedNext(to mask: UInt32) -> UInt32 {
        var out: UInt32 = 0
        for a in 0..<rules.count where mask & (1 << UInt32(a)) != 0 { for b in 0..<rules.count where rules[a][b] { out |= 1 << UInt32(b) } }
        return out
    }
    /// Remove tiles that have no support in a neighbour. Returns false on contradiction (an empty domain).
    mutating func propagate(from start: [Int]) -> Bool {
        var queue = start
        while let i = queue.popLast() {
            let allow = allowedNext(to: domains[i])
            for n in neighbours(i) {
                let nd = domains[n] & allow
                if nd == 0 { return false }
                if nd != domains[n] { domains[n] = nd; queue.append(n) }
            }
        }
        return true
    }
    mutating func fix(_ i: Int, _ tile: Int) -> Bool { domains[i] = 1 << UInt32(tile); return propagate(from: [i]) }

    /// Collapse with backtracking. Picks the cell with the fewest options, tries tiles by weighted random order.
    mutating func solve(_ rng: inout PCG32, depthLimit: Int = 20000) -> Bool {
        var steps = 0
        func rec(_ s: inout Wfc, _ rng: inout PCG32) -> Bool {
            steps += 1; if steps > depthLimit { return false }
            var best = -1, bestCount = 99
            for i in 0..<s.domains.count {
                let c = s.domains[i].nonzeroBitCount
                if c > 1 && (c < bestCount || (c == bestCount && rng.below(2) == 0)) { best = i; bestCount = c }
            }
            if best < 0 { return true }                              // everything has exactly one tile
            var options = (0..<tileCount).filter { s.domains[best] & (1 << UInt32($0)) != 0 }
            var order: [Int] = []
            while !options.isEmpty {                                  // weighted order without replacement
                let tot = options.reduce(0.0) { $0 + weights[$1] }; var r = rng.unit() * tot; var k = 0
                while k < options.count - 1 { r -= weights[options[k]]; if r < 0 { break }; k += 1 }
                order.append(options.remove(at: k))
            }
            for t in order {
                var trial = s
                if trial.fix(best, t) && rec(&trial, &rng) { s = trial; return true }
                s.backtracks += 1
            }
            return false
        }
        var copy = self
        let ok = rec(&copy, &rng)
        if ok { self = copy } else { backtracks = copy.backtracks }
        return ok
    }
    func tile(_ x: Int, _ y: Int) -> Int { domains[y * w + x].trailingZeroBitCount }
}

func valid(_ s: Wfc) -> Bool {
    for y in 0..<s.h { for x in 0..<s.w {
        if s.domains[y * s.w + x].nonzeroBitCount != 1 { return false }
        if x + 1 < s.w && !s.rules[s.tile(x, y)][s.tile(x + 1, y)] { return false }
        if y + 1 < s.h && !s.rules[s.tile(x, y)][s.tile(x, y + 1)] { return false }
    } }
    return true
}
