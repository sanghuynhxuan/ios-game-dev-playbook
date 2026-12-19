import Foundation

var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

// 1. reference vector from the PCG paper demo (seed 42, stream 54)
var ref = PCG32(seed: 42, stream: 54)
let first = (0..<6).map { _ in ref.nextU32() }
check(first == [0xa15c02b7, 0x7b47f409, 0xba1d3330, 0x83d2f293, 0xbfa4784b, 0xcbed606e], "PCG32 matches published reference vector")

// 2. same seed, same sequence; different seed, different
var a = PCG32(seed: 7), b = PCG32(seed: 7), c = PCG32(seed: 8)
let sa = (0..<100).map { _ in a.nextU32() }, sb = (0..<100).map { _ in b.nextU32() }, sc = (0..<100).map { _ in c.nextU32() }
check(sa == sb, "same seed gives same 100 values")
check(sa != sc, "different seed gives different values")

// 3. uniformity: chi-square over 10 buckets, 100k draws (df=9, 99.9% critical = 27.88)
var u = PCG32(seed: 123)
var buckets = [Int](repeating: 0, count: 10)
for _ in 0..<100_000 { buckets[u.below(10)] += 1 }
let expected = 10_000.0
let chi = buckets.reduce(0.0) { $0 + pow(Double($1) - expected, 2) / expected }
check(chi < 27.88, "uniform over 10 buckets (chi2 = \(String(format: "%.2f", chi)) < 27.88)")

// 4. unit() stays in [0,1) and mean near 0.5
var m = PCG32(seed: 5)
var sum = 0.0, inRange = true
for _ in 0..<100_000 { let x = m.unit(); sum += x; if x < 0 || x >= 1 { inRange = false } }
check(inRange && abs(sum / 100_000 - 0.5) < 0.01, "unit() in [0,1), mean ~ 0.5")

// 5. shuffle is a permutation and reproducible
var deck1 = Array(0..<52), deck2 = Array(0..<52)
var r1 = PCG32(seed: 99), r2 = PCG32(seed: 99)
r1.shuffle(&deck1); r2.shuffle(&deck2)
check(deck1 == deck2 && deck1.sorted() == Array(0..<52) && deck1 != Array(0..<52), "shuffle: permutation, reproducible, actually moved")

// 6. fork: same label same stream, different label different stream, parent untouched
let parent = PCG32(seed: 2024)
var f1 = parent.fork("loot"), f2 = parent.fork("loot"), f3 = parent.fork("ai")
check(f1.nextU32() == f2.nextU32(), "fork with same label is identical")
check(f1.nextU32() != f3.nextU32() || f1.nextU32() != f3.nextU32(), "fork with other label differs")

// 7. replay test: a tiny game driven by a seed + input log
struct Sim {
    var main: PCG32          // gameplay stream
    var cosmetic: PCG32      // particles, screen shake
    var gold = 0, hp = 30, log: [Int] = []
    init(seed: UInt64) { let root = PCG32(seed: seed); main = root.fork("gameplay"); cosmetic = root.fork("cosmetic") }
    mutating func step(input: Int, particles: Int) {
        for _ in 0..<particles { _ = cosmetic.unit() }        // visuals may draw any number of values
        let dmg = main.int(in: 0...6) + input
        hp -= dmg
        if main.chance(0.3) { gold += main.int(in: 1...10) }
        log.append(hp * 1000 + gold)
    }
}
let inputs = (0..<200).map { $0 % 3 }
func run(seed: UInt64, particleCount: (Int) -> Int) -> [Int] {
    var s = Sim(seed: seed)
    for (i, inp) in inputs.enumerated() { s.step(input: inp, particles: particleCount(i)) }
    return s.log
}
let r_a = run(seed: 1, particleCount: { _ in 0 })
let r_b = run(seed: 1, particleCount: { _ in 0 })
check(r_a == r_b && fnv(r_a) == fnv(r_b), "replay from seed + input log reproduces every step")
check(run(seed: 1, particleCount: { 5 + $0 % 7 }) == r_a, "cosmetic draws (forked stream) do not change gameplay")
check(run(seed: 2, particleCount: { _ in 0 }) != r_a, "different seed changes the run")

// 8. the trap: one shared stream is fragile
func fragile(extra: Int) -> [Int] {
    var g = PCG32(seed: 1); var gold = 0, hp = 30, out: [Int] = []
    for (i, inp) in inputs.enumerated() {
        if i == 3 { for _ in 0..<extra { _ = g.unit() } }       // someone adds one particle effect
        hp -= g.int(in: 0...6) + inp
        if g.chance(0.3) { gold += g.int(in: 1...10) }
        out.append(hp * 1000 + gold)
    }
    return out
}
check(fragile(extra: 0) != fragile(extra: 1), "shared single stream: one extra draw changes the whole future")

// 9. xorshift and splitmix are deterministic
var x1 = XorShift64Star(seed: splitmix64(20260101)), x2 = XorShift64Star(seed: splitmix64(20260101))
check((0..<10).map { _ in x1.next() } == (0..<10).map { _ in x2.next() }, "xorshift64* + splitmix64 deterministic")

if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
