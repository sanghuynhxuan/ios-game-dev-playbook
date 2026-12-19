var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

import Foundation
func make(_ rows: [String]) -> Board {
    var b = Board(w: rows[0].count, h: rows.count, colors: 6)
    for (y, r) in rows.enumerated() { for (x, ch) in r.enumerated() { b[x, y] = Int(String(ch))! } }
    return b
}
var rng = PCG32(seed: 42)

// 1. finder
let t = make(["00012", "34512", "34552", "34012", "12312"])
let m = findMatches(t)
check(m.contains(0) && m.contains(1) && m.contains(2), "finds horizontal run of 3")
check(m.contains(0 * 5 + 3) == false && m.contains(0 * 5 + 4) && m.contains(1 * 5 + 4) && m.contains(2 * 5 + 4) && m.contains(3 * 5 + 4) && m.contains(4 * 5 + 4), "finds vertical run of 5 in last column")
check(findMatches(make(["0102", "1020", "0201", "2010"])).isEmpty, "no false positives on a checker like board")

// 2. initial boards never contain a match
var clean = true
for s in 0..<500 { var r = PCG32(seed: UInt64(s)); var b = Board(); fillNoMatches(&b, &r); if !findMatches(b).isEmpty { clean = false } }
check(clean, "500 random initial boards: zero matches")

// 3. gravity
var g = make(["11", "22", "33"])
g[0, 1] = -1; g[1, 2] = -1
applyGravity(&g)
check(g[0, 0] == -1 && g[0, 1] == 1 && g[0, 2] == 3 && g[1, 0] == -1 && g[1, 1] == 1 && g[1, 2] == 2, "gravity drops tiles and keeps order per column")

// 4. resolve leaves a stable full board; cascades happen sometimes
var cascadeSeen = 0, stable = true, full = true
for s in 0..<300 {
    var r = PCG32(seed: UInt64(1000 + s)); var b = Board(); fillNoMatches(&b, &r)
    guard let mv = legalMoves(b).first else { continue }
    b = swapped(b, mv.0, mv.1, mv.2, mv.3)
    let res = resolve(&b, &r)
    if res.cascades >= 2 { cascadeSeen += 1 }
    if !findMatches(b).isEmpty { stable = false }
    if b.cells.contains(-1) { full = false }
}
check(stable && full, "after resolve: no matches left, board is full (300 moves)")
check(cascadeSeen > 10, "cascades occur (\(cascadeSeen) of 300 moves chained 2 or more)")

// 5. scoring multiplier rises with depth
var sb = make(["000", "111", "222"]); var r2 = PCG32(seed: 1)
let sres = resolve(&sb, &r2)
check(sres.cleared >= 9 && sres.score >= 90, "three rows clear for score \(sres.score) (at least 90 at x1, more if a chain follows)")

// 6. deadlock: a board with no legal move
var dead = make(["01230123", "23012301", "01230123", "23012301", "01230123", "23012301", "01230123", "23012301"])
check(findMatches(dead).isEmpty && legalMoves(dead).isEmpty, "pattern board is a true deadlock (no matches, no moves)")
var r3 = PCG32(seed: 9)
let shuffles = ensurePlayable(&dead, &r3)
check(shuffles >= 1 && !legalMoves(dead).isEmpty, "reshuffle found a playable board in \(shuffles) shuffle(s)")
check(findMatches(dead).isEmpty && !dead.cells.contains(-1), "reshuffled board is full and has no pending matches")

// 7. determinism
func play(_ seed: UInt64) -> Int { var r = PCG32(seed: seed); var b = Board(); fillNoMatches(&b, &r); var total = 0
    for _ in 0..<30 { if legalMoves(b).isEmpty { _ = ensurePlayable(&b, &r) }; let mv = legalMoves(b)[0]; b = swapped(b, mv.0, mv.1, mv.2, mv.3); total += resolve(&b, &r).score }
    return total }
check(play(5) == play(5) && play(5) != play(6), "30 move game is reproducible from its seed")
let firstMoves = legalMoves({ var r = PCG32(seed: 3); var b = Board(); fillNoMatches(&b, &r); return b }()).count
check(firstMoves > 0, "fresh board has \(firstMoves) legal moves")
if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
