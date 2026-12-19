import Foundation

/// PCG32 (XSH RR 64/32). Small, fast, good statistics, fully portable.
/// Different `stream` values give independent sequences from the same seed.
struct PCG32: RandomNumberGenerator {
    private(set) var state: UInt64 = 0
    private var inc: UInt64 = 0

    init(seed: UInt64, stream: UInt64 = 54) {
        inc = (stream << 1) | 1
        _ = nextU32()
        state &+= seed
        _ = nextU32()
    }

    mutating func nextU32() -> UInt32 {
        let old = state
        state = old &* 6364136223846793005 &+ inc
        let xorshifted = UInt32(truncatingIfNeeded: ((old >> 18) ^ old) >> 27)
        let rot = UInt32(truncatingIfNeeded: old >> 59)
        return (xorshifted >> rot) | (xorshifted << ((~rot &+ 1) & 31))
    }

    // RandomNumberGenerator conformance lets you use Swift's shuffled(using:) etc.
    mutating func next() -> UInt64 { (UInt64(nextU32()) << 32) | UInt64(nextU32()) }

    /// Unbiased integer in 0..<bound (rejection sampling, no modulo bias).
    mutating func below(_ bound: Int) -> Int {
        precondition(bound > 0)
        let b = UInt32(bound)
        let threshold = (0 &- b) % b
        while true {
            let r = nextU32()
            if r >= threshold { return Int(r % b) }
        }
    }

    mutating func int(in r: ClosedRange<Int>) -> Int { r.lowerBound + below(r.count) }

    /// Double in [0, 1) with 53 random bits.
    mutating func unit() -> Double { Double(next() >> 11) * (1.0 / 9007199254740992.0) }

    mutating func chance(_ p: Double) -> Bool { unit() < p }

    mutating func shuffle<T>(_ a: inout [T]) {
        if a.count < 2 { return }
        for i in stride(from: a.count - 1, to: 0, by: -1) { a.swapAt(i, below(i + 1)) }
    }

    /// Fork a named, independent stream. Same parent seed + same label = same child, always.
    /// Drawing from the child never advances the parent, so adding a cosmetic draw
    /// in one system cannot change results in another.
    func fork(_ label: String) -> PCG32 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in label.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return PCG32(seed: state ^ h, stream: h)
    }
}

/// SplitMix64: use it to turn one small seed (like a day number) into a good 64-bit seed.
func splitmix64(_ x: UInt64) -> UInt64 {
    var z = x &+ 0x9E3779B97F4A7C15
    z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
    z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
    return z ^ (z >> 31)
}

/// Marsaglia xorshift64*: even smaller, fine for particles and cosmetics.
struct XorShift64Star: RandomNumberGenerator {
    var s: UInt64
    init(seed: UInt64) { s = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        s ^= s >> 12; s ^= s << 25; s ^= s >> 27
        return s &* 2685821657736338717
    }
}

func fnv(_ values: [Int]) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for v in values { for k in 0..<8 { h ^= UInt64((UInt64(bitPattern: Int64(v)) >> (8 * UInt64(k))) & 0xFF); h = h &* 0x100000001b3 } }
    return h
}
