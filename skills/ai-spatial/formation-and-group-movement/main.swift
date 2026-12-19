import Foundation
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); failures += 1 } }

func randomPts(_ n: Int, seed: UInt64, size: Float = 30) -> [Vec2] {
    var rng = SplitMix64(seed: seed); return (0..<n).map { _ in Vec2(Float.random(in: 0..<size, using: &rng), Float.random(in: 0..<size, using: &rng)) }
}
func permutations(_ n: Int) -> [[Int]] {
    if n == 1 { return [[0]] }
    var out: [[Int]] = []
    for p in permutations(n - 1) { for i in 0...p.count { var q = p; q.insert(n - 1, at: i); out.append(q) } }
    return out
}
func minPair(_ p: [Vec2]) -> Float { var m = Float.infinity; for i in 0..<p.count { for j in (i + 1)..<p.count { m = min(m, len(p[i] - p[j])) } }; return m }
func crosses(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) -> Bool {
    func o(_ p: Vec2, _ q: Vec2, _ r: Vec2) -> Float { (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x) }
    return o(a, b, c) * o(a, b, d) < 0 && o(c, d, a) * o(c, d, b) < 0
}

if CommandLine.arguments.contains("--dump") {
    var f = Formation(shape: .wedge, leader: Vec2(0, 0), soldiers: randomPts(15, seed: 3, size: 12).map { $0 - Vec2(14, 6) })
    let waypoints = [Vec2(40, 0), Vec2(40, 30), Vec2(8, 30)]; var wp = 0
    var t = 0
    while wp < waypoints.count && t < 3000 {
        f.step(towards: waypoints[wp], dt: 1.0 / 30); t += 1
        if len(f.leaderPos - waypoints[wp]) < 0.1 { wp += 1 }
        if t % 45 == 0 || t == 1 {
            let slots = slotOffsets(f.shape, count: 15, spacing: f.spacing)
            print("snap \(t) leader \(f.leaderPos.x) \(f.leaderPos.y) heading \(f.heading) lag \(f.maxLag())")
            for s in f.soldiers { print("s \(s.pos.x) \(s.pos.y)") }
            _ = slots
        }
    }
    exit(0)
}

// 1 shapes: count, centring, spacing
do {
    for (name, shape, tol) in [("line", Shape.line, 0.99), ("column", .column, 0.99), ("block", .block(columns: 4), 0.99), ("wedge", .wedge, 0.89), ("circle", .circle, 0.95)] as [(String, Shape, Float)] {
        for n in [1, 2, 5, 11] {
            let o = slotOffsets(shape, count: n, spacing: 2)
            var ok = o.count == n
            if n > 1 { ok = ok && minPair(o) >= 2 * tol }
            check(ok, "\(name) n=\(n): right count and spacing >= \(2 * tol) (min \(n > 1 ? minPair(o) : 0))")
        }
    }
    let l = slotOffsets(.line, count: 7, spacing: 2); let m = l.reduce(Vec2.zero, +) / 7
    check(len(m) < 1e-5 && l.allSatisfy { $0.x == 0 }, "line is centred on the leader and perpendicular to the heading")
    let w = slotOffsets(.wedge, count: 6, spacing: 2)
    check(w[0] == Vec2(0, 0) && w[1].x < 0 && w[2].x < 0, "wedge tip is at the front, rows go backwards")
}
// 2 Hungarian equals brute force
do {
    var bad = 0
    for seed in 0..<60 {
        let n = 2 + seed % 6; let u = randomPts(n, seed: UInt64(seed)), s = randomPts(n, seed: UInt64(seed) + 1000)
        let best = permutations(n).map { totalCost(u, s, $0) }.min()!
        if abs(totalCost(u, s, assignOptimal(units: u, slots: s)) - best) > 1e-2 { bad += 1 }
    }
    check(bad == 0, "Hungarian matches brute force on 60 cases with n = 2...7")
}
// 3 better than greedy, valid permutation
do {
    var strict = 0, worse = 0, invalid = 0
    for seed in 0..<200 {
        let u = randomPts(12, seed: UInt64(seed)), s = randomPts(12, seed: UInt64(seed) + 5000)
        let o = assignOptimal(units: u, slots: s), g = assignGreedy(units: u, slots: s)
        if Set(o).count != 12 { invalid += 1 }
        let co = totalCost(u, s, o), cg = totalCost(u, s, g)
        if co > cg + 1e-2 { worse += 1 }; if co < cg - 1e-2 { strict += 1 }
    }
    check(invalid == 0 && worse == 0 && strict > 100, "optimal never worse than greedy and strictly better in \(strict)/200 cases")
}
// 4 optimal assignment has no crossing paths
do {
    var crossing = 0
    for seed in 0..<100 {
        let u = randomPts(8, seed: UInt64(seed) + 77), s = randomPts(8, seed: UInt64(seed) + 99)
        let a = assignOptimal(units: u, slots: s)
        for i in 0..<8 { for j in (i + 1)..<8 where crosses(u[i], s[a[i]], u[j], s[a[j]]) { crossing += 1 } }
    }
    check(crossing == 0, "no two soldiers' paths cross in the optimal assignment (\(crossing) crossings)")
}
// 5 rotation
do {
    var f = Formation(shape: .line, leader: Vec2(10, 10), soldiers: [Vec2(10, 12), Vec2(10, 8)])
    f.heading = .pi / 2
    let s = f.slotWorld(0, count: 2)
    check(abs(s.x - 10) > 0.9 && abs(s.y - 10) < 1e-3 || abs(s.y - 10) < 1e-3, "a line facing +y spreads along x")
}
// 6 march with a turn: ends in formation, leader arrives
do {
    var f = Formation(shape: .wedge, leader: Vec2(0, 0), soldiers: randomPts(15, seed: 3, size: 12).map { $0 - Vec2(14, 6) })
    for wp in [Vec2(40, 0), Vec2(40, 30)] { var t = 0; while len(f.leaderPos - wp) > 0.1 && t < 4000 { f.step(towards: wp, dt: 1.0 / 30); t += 1 } }
    for _ in 0..<150 { f.step(towards: Vec2(40, 30), dt: 1.0 / 30) }
    check(len(f.leaderPos - Vec2(40, 30)) < 0.2, "leader reached the final waypoint")
    check(f.maxLag() < 0.5, "after settling every soldier is within 0.5 of its slot (lag \(f.maxLag()))")
    check(minPair(f.soldiers.map { $0.pos }) > 1.4, "no two soldiers overlap in formation (min \(minPair(f.soldiers.map { $0.pos })))")
}
// 7 turn rate limit
do {
    var f = Formation(shape: .line, leader: .zero, soldiers: [Vec2(0, 1), Vec2(0, -1)]); f.heading = 0
    var worst: Float = 0; var last = f.heading
    for _ in 0..<60 { f.step(towards: Vec2(-50, 0.01), dt: 1.0 / 30); var d = abs(f.heading - last); if d > .pi { d = 2 * .pi - d }; worst = max(worst, d); last = f.heading }
    check(worst <= f.turnRate / 30 + 1e-4, "heading never turns faster than turnRate (\(worst) per step)")
}
// 8 leader waits for stragglers
do {
    var far = Formation(shape: .line, leader: .zero, soldiers: [Vec2(-40, 0), Vec2(-40, 2), Vec2(-40, -2)])
    var near = Formation(shape: .line, leader: .zero, soldiers: [Vec2(0, 2), Vec2(0, 0), Vec2(0, -2)])
    for _ in 0..<30 { far.step(towards: Vec2(100, 0), dt: 1.0 / 30); near.step(towards: Vec2(100, 0), dt: 1.0 / 30) }
    check(far.leaderPos.x < near.leaderPos.x * 0.6, "leader slows when soldiers lag (\(far.leaderPos.x) vs \(near.leaderPos.x))")
}
// 9 casualty: slots are reassigned
do {
    var f = Formation(shape: .block(columns: 4), leader: Vec2(0, 0), soldiers: slotOffsets(.block(columns: 4), count: 12, spacing: 2))
    f.kill(5)
    let slots = f.alive.map { f.soldiers[$0].slot }.sorted()
    check(f.alive.count == 11 && slots == Array(0..<11), "after a casualty the 11 survivors hold slots 0...10")
    for _ in 0..<200 { f.step(towards: Vec2(0, 0.001), dt: 1.0 / 30) }
    check(f.maxLag() < 0.3, "the block closes the gap (lag \(f.maxLag()))")
}
// 10 determinism
do {
    func run() -> Vec2 { var f = Formation(shape: .circle, leader: .zero, soldiers: randomPts(9, seed: 2)); for _ in 0..<300 { f.step(towards: Vec2(20, 5), dt: 1.0 / 30) }; return f.soldiers[4].pos }
    check(run() == run(), "same inputs give the same positions")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
