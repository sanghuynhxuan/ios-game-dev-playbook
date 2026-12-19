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

struct Board {
    let w: Int, h: Int, colors: Int
    var cells: [Int]                  // -1 empty
    subscript(x: Int, y: Int) -> Int { get { cells[y * w + x] } set { cells[y * w + x] = newValue } }   // y = 0 is the top row
    init(w: Int = 8, h: Int = 8, colors: Int = 6) { self.w = w; self.h = h; self.colors = colors; cells = Array(repeating: -1, count: w * h) }
}

/// Every cell that belongs to a horizontal or vertical run of 3 or more.
func findMatches(_ b: Board) -> Set<Int> {
    var out = Set<Int>()
    for y in 0..<b.h {
        var x = 0
        while x < b.w {
            var e = x; while e + 1 < b.w && b[e + 1, y] == b[x, y] && b[x, y] >= 0 { e += 1 }
            if e - x >= 2 { for k in x...e { out.insert(y * b.w + k) } }
            x = e + 1
        }
    }
    for x in 0..<b.w {
        var y = 0
        while y < b.h {
            var e = y; while e + 1 < b.h && b[x, e + 1] == b[x, y] && b[x, y] >= 0 { e += 1 }
            if e - y >= 2 { for k in y...e { out.insert(k * b.w + x) } }
            y = e + 1
        }
    }
    return out
}

/// Fill without ever creating a match: reject any colour that would complete a run of 3 to the left or above.
func fillNoMatches(_ b: inout Board, _ rng: inout PCG32) {
    for y in 0..<b.h { for x in 0..<b.w {
        var c: Int
        repeat {
            c = rng.below(b.colors)
        } while (x >= 2 && b[x - 1, y] == c && b[x - 2, y] == c) || (y >= 2 && b[x, y - 1] == c && b[x, y - 2] == c)
        b[x, y] = c
    } }
}

func applyGravity(_ b: inout Board) {
    for x in 0..<b.w {
        var write = b.h - 1
        for y in stride(from: b.h - 1, through: 0, by: -1) where b[x, y] >= 0 { b[x, write] = b[x, y]; if write != y { b[x, y] = -1 }; write -= 1 }
    }
}

func refill(_ b: inout Board, _ rng: inout PCG32) { for i in 0..<b.cells.count where b.cells[i] < 0 { b.cells[i] = rng.below(b.colors) } }

struct ResolveResult { var cascades = 0, cleared = 0, score = 0 }

/// Clear matches, drop, refill, repeat until stable. Score grows with the cascade depth (x1, x2, x3 ...).
func resolve(_ b: inout Board, _ rng: inout PCG32) -> ResolveResult {
    var r = ResolveResult()
    while true {
        let m = findMatches(b)
        if m.isEmpty { return r }
        r.cascades += 1; r.cleared += m.count; r.score += m.count * 10 * r.cascades
        for i in m { b.cells[i] = -1 }
        applyGravity(&b); refill(&b, &rng)
    }
}

func swapped(_ b: Board, _ x1: Int, _ y1: Int, _ x2: Int, _ y2: Int) -> Board { var c = b; let t = c[x1, y1]; c[x1, y1] = c[x2, y2]; c[x2, y2] = t; return c }

/// All legal swaps (adjacent cells whose swap creates a match).
func legalMoves(_ b: Board) -> [(Int, Int, Int, Int)] {
    var out: [(Int, Int, Int, Int)] = []
    for y in 0..<b.h { for x in 0..<b.w {
        if x + 1 < b.w && !findMatches(swapped(b, x, y, x + 1, y)).isEmpty { out.append((x, y, x + 1, y)) }
        if y + 1 < b.h && !findMatches(swapped(b, x, y, x, y + 1)).isEmpty { out.append((x, y, x, y + 1)) }
    } }
    return out
}

/// If no move exists, shuffle the existing tiles until the board has no matches and at least one move.
func ensurePlayable(_ b: inout Board, _ rng: inout PCG32) -> Int {
    var shuffles = 0
    while legalMoves(b).isEmpty {
        shuffles += 1
        var cells = b.cells
        for i in stride(from: cells.count - 1, to: 0, by: -1) { cells.swapAt(i, rng.below(i + 1)) }
        b.cells = cells
        if !findMatches(b).isEmpty { _ = resolve(&b, &rng) }
        if shuffles > 100 { fillNoMatches(&b, &rng) }
    }
    return shuffles
}
