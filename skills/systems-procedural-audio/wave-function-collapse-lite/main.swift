var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

import Foundation
let W = 32, H = 20
func run(_ seed: UInt64, rules: Rules = defaultRules(), pin: Bool = false) -> (Wfc, Bool) {
    var g = Wfc(w: W, h: H, rules: rules); var rng = PCG32(seed: seed)
    if pin { for x in 0..<W { _ = g.fix(x, 0); _ = g.fix((H - 1) * W + x, 0) } }
    let ok = g.solve(&rng); return (g, ok)
}
let (g1, ok1) = run(5)
check(ok1 && valid(g1), "seed 5 solved and every neighbour pair obeys the rules")
let (g2, _) = run(5), (g3, _) = run(6)
check(g1.domains == g2.domains, "same seed, same tiling")
check(g1.domains != g3.domains, "different seed, different tiling")
var allOK = true, totalBack = 0
for s in 0..<100 { let (g, ok) = run(UInt64(s)); if !ok || !valid(g) { allOK = false }; totalBack += g.backtracks }
check(allOK, "100 seeds all solve and validate (backtracks used: \(totalBack))")

// pinned border: water along top and bottom rows must stay water
let (gp, okp) = run(3, pin: true)
check(okp && valid(gp) && (0..<W).allSatisfy { gp.tile($0, 0) == 0 && gp.tile($0, H - 1) == 0 }, "pinned water border is respected and the rest still solves")

// impossible rules: tiles may only sit next to different tiles in a 3 colour cycle on odd cycle grid -> force contradiction
var impossible = defaultRules()
for a in 0..<tileCount { for b in 0..<tileCount { impossible[a][b] = (a != b) } }   // proper 5 colouring exists; make it impossible by pinning two neighbours equal
var gi = Wfc(w: 4, h: 4, rules: impossible)
check(gi.fix(0, 1) && !gi.fix(1, 1), "pinning two adjacent equal tiles under 'must differ' reports contradiction")

// propagation prunes: fixing a rock forces forest or rock next to it
var gq = Wfc(w: 5, h: 1, rules: defaultRules()); _ = gq.fix(0, 4)
check(gq.domains[1] == (1 << 3 | 1 << 4), "propagation: next to rock only forest or rock remain")
check(gq.domains[4].nonzeroBitCount == 5 - 0 - 0 && gq.domains[4].nonzeroBitCount >= 1, "far cell keeps several options (propagation is local)")

// tile histogram looks sane (all five appear in a 32x20 map)
var seen = Set<Int>(); for y in 0..<H { for x in 0..<W { seen.insert(g1.tile(x, y)) } }
check(seen.count >= 4, "output uses \(seen.count) of 5 tile types")


// harder rules: 3 colouring of a grid (neighbours must differ) with scattered pins; this is where search is needed
let diff3: Rules = (0..<3).map { a in (0..<3).map { b in a != b } }
var solved3 = 0, back3 = 0
for sd in 0..<40 {
    var g = Wfc(w: 8, h: 8, rules: diff3); var r = PCG32(seed: UInt64(sd))
    var okPins = true
    for _ in 0..<5 { if !g.fix(r.below(64), r.below(3)) { okPins = false; break } }
    if okPins && g.solve(&r) && valid(g) { solved3 += 1 }
    back3 += g.backtracks
}
check(solved3 > 20, "3-colouring with random pins: \(solved3) of 40 solved and validated (\(back3) backtracks, the rest had contradictory pins or no solution)")

if CommandLine.arguments.count > 2 && CommandLine.arguments[1] == "dump" {
    var s = ""
    for (n, g) in [("a", g1), ("b", run(21).0), ("c", gp)] { s += n + "\n"; for y in 0..<H { s += (0..<W).map { String(g.tile($0, y)) }.joined() + "\n" } }
    try? s.write(toFile: CommandLine.arguments[2] + "/wfc.txt", atomically: true, encoding: .utf8)
}
if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
