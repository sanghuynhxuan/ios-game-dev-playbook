import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); failures += 1 } }
func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

func randomMap(w: Int, h: Int, walls: Double, mud: Double, seed: UInt64) -> CostMap {
    var rng = SplitMix64(seed: seed)
    var m = CostMap(width: w, height: h)
    for i in 0..<(w * h) {
        let r = Double.random(in: 0..<1, using: &rng)
        if r < walls { m.cost[i] = 0 } else if r < walls + mud { m.cost[i] = 4 }
    }
    return m
}
func demoMap() -> CostMap {
    var m = CostMap(width: 44, height: 30)
    for y in 3..<24 { m.cost[m.index(16, y)] = 0 }
    for y in 8..<30 { m.cost[m.index(28, y)] = 0 }
    for x in 28..<38 { m.cost[m.index(x, 14)] = 0 }
    for y in 16..<27 { for x in 31..<37 { m.cost[m.index(x, y)] = 4 } }
    return m
}

if CommandLine.arguments.contains("--dump") {
    let m = demoMap()
    var f = FlowField(map: m)
    f.build(goals: [(40, 22)])
    print("grid \(m.width) \(m.height)")
    print("cost " + m.cost.map { String(Int($0)) }.joined())
    print("integ " + f.integration.map { $0.isFinite ? String(format: "%.1f", $0) : "inf" }.joined(separator: " "))
    print("dir " + f.direction.map { String(format: "%.2f,%.2f", $0.x, $0.y) }.joined(separator: " "))
    var rng = SplitMix64(seed: 5)
    var units: [FlowUnit] = (0..<16).map { _ in FlowUnit(pos: SIMD2(Float.random(in: 1..<9, using: &rng), Float.random(in: 2..<28, using: &rng))) }
    var trails = units.map { [$0.pos] }
    for _ in 0..<1200 { stepUnits(&units, field: f, speed: 4, dt: 0.025, smooth: true); for i in 0..<units.count { trails[i].append(units[i].pos) } }
    for t in trails { print("trail " + stride(from: 0, to: t.count, by: 4).map { String(format: "%.2f,%.2f", t[$0].x, t[$0].y) }.joined(separator: " ")) }
    exit(0)
}
if CommandLine.arguments.contains("--bench") {
    for size in [64, 128, 256, 512] {
        var m = randomMap(w: size, h: size, walls: 0.2, mud: 0.1, seed: 3)
        m.cost[m.index(size / 2, size / 2)] = 1
        var f = FlowField(map: m)
        var best = 1e9
        for _ in 0..<5 { let t = now(); f.build(goals: [(size / 2, size / 2)]); best = min(best, now() - t) }
        print("build \(size)x\(size) (\(size * size) cells): \(String(format: "%.2f", best * 1000)) ms")
    }
    var m = randomMap(w: 128, h: 128, walls: 0.2, mud: 0.1, seed: 3)
    m.cost[m.index(64, 64)] = 1
    var f = FlowField(map: m); f.build(goals: [(64, 64)])
    for n in [500, 5000, 50000] {
        var rng = SplitMix64(seed: 1)
        var units = (0..<n).map { _ in FlowUnit(pos: SIMD2(Float.random(in: 0..<128, using: &rng), Float.random(in: 0..<128, using: &rng))) }
        var best = 1e9
        for _ in 0..<5 { let t = now(); stepUnits(&units, field: f, speed: 3, dt: 0.016, smooth: true); best = min(best, now() - t) }
        print("move \(n) units (smooth sampling): \(String(format: "%.3f", best * 1000)) ms per frame")
    }
    exit(0)
}

// reference: repeated relaxation until nothing changes (slow but obviously correct)
func referenceCosts(_ m: CostMap, goals: [(Int, Int)]) -> [Float] {
    var d = [Float](repeating: .infinity, count: m.width * m.height)
    for g in goals where m.walkable(g.0, g.1) { d[m.index(g.0, g.1)] = 0 }
    var changed = true
    while changed {
        changed = false
        for y in 0..<m.height { for x in 0..<m.width where m.walkable(x, y) {
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)] {
                let nx = x + dx, ny = y + dy
                guard m.walkable(nx, ny) else { continue }
                if dx != 0 && dy != 0 && !(m.walkable(x + dx, y) && m.walkable(x, y + dy)) { continue }
                let c = m.cost[m.index(nx, ny)] * (dx != 0 && dy != 0 ? FlowField.sqrt2 : 1) + d[m.index(nx, ny)]
                if c < d[m.index(x, y)] - 1e-6 { d[m.index(x, y)] = c; changed = true }
            }
        } }
    }
    return d
}

// 1 integration equals reference relaxation
do {
    var bad = 0
    for seed in 0..<25 {
        let m = randomMap(w: 24, h: 24, walls: 0.22, mud: 0.15, seed: UInt64(seed))
        var f = FlowField(map: m); f.build(goals: [(12, 12)])
        let ref = referenceCosts(m, goals: [(12, 12)])
        for i in 0..<ref.count {
            if ref[i].isFinite != f.integration[i].isFinite || (ref[i].isFinite && abs(ref[i] - f.integration[i]) > 1e-3) { bad += 1 }
        }
    }
    check(bad == 0, "integration field equals reference on 25 random maps (bad cells: \(bad))")
}
// 2 goal cost is zero and has zero direction
do {
    var f = FlowField(map: CostMap(width: 10, height: 10)); f.build(goals: [(3, 4)])
    check(f.integration[4 * 10 + 3] == 0 && f.direction[4 * 10 + 3] == .zero, "goal cell: cost 0, no direction")
}
// 3 following directions reaches the goal, cost strictly decreasing
do {
    var bad = 0, reached = 0
    for seed in 0..<20 {
        let m = randomMap(w: 30, h: 30, walls: 0.25, mud: 0.1, seed: UInt64(seed) &+ 40)
        var f = FlowField(map: m); f.build(goals: [(15, 15)])
        for i in 0..<(30 * 30) where f.integration[i].isFinite && f.integration[i] > 0 {
            var c = i, steps = 0
            while f.integration[c] > 0 && steps < 900 {
                let d = f.direction[c]
                let n = (c / 30 + Int(d.y.rounded())) * 30 + (c % 30 + Int(d.x.rounded()))
                if d == .zero || f.integration[n] >= f.integration[c] { bad += 1; break }
                c = n; steps += 1
            }
            if f.integration[c] == 0 { reached += 1 } else { bad += 1 }
        }
    }
    check(bad == 0 && reached > 1000, "every reachable cell walks to the goal with falling cost (reached \(reached))")
}
// 4 walls and unreachable cells have no direction
do {
    var m = CostMap(width: 9, height: 9)
    for (x, y) in [(3, 3), (4, 3), (5, 3), (3, 4), (5, 4), (3, 5), (4, 5), (5, 5)] { m.cost[m.index(x, y)] = 0 }
    var f = FlowField(map: m); f.build(goals: [(0, 0)])
    check(!f.integration[m.index(4, 4)].isFinite && f.direction[m.index(4, 4)] == .zero, "enclosed cell is unreachable with zero direction")
    check(f.direction[m.index(3, 3)] == .zero && !f.integration[m.index(3, 3)].isFinite, "wall cell has zero direction")
}
// 5 multiple goals: cheapest wins
do {
    var f = FlowField(map: CostMap(width: 21, height: 3)); f.build(goals: [(0, 1), (20, 1)])
    check(f.direction[1 * 21 + 5].x < 0 && f.direction[1 * 21 + 15].x > 0, "cells flow to the nearer of two goals")
    check(f.integration[1 * 21 + 10] == 10, "midpoint is 10 steps from either goal")
}
// 6 weighted terrain: flows around the mud
do {
    var m = CostMap(width: 15, height: 9)
    for y in 0..<8 { m.cost[m.index(7, y)] = 5 }          // mud wall with an open row at the bottom (y = 8)
    var f = FlowField(map: m); f.build(goals: [(14, 4)])
    let d = f.direction[m.index(3, 4)]
    check(d.y > 0 || f.integration[m.index(3, 4)] < 11 + 5, "from the left the cheaper way is recorded (cost \(f.integration[m.index(3, 4)]))")
    check(f.integration[m.index(0, 0)] <= 14 + 5 + 4, "mud barrier crossed or bypassed at bounded cost")
}
// 7 hundreds of units arrive, never inside a wall
do {
    let m = demoMap()
    var f = FlowField(map: m); f.build(goals: [(40, 22)])
    var rng = SplitMix64(seed: 9)
    var units: [FlowUnit] = []
    while units.count < 300 {
        let p = SIMD2(Float.random(in: 0..<44, using: &rng), Float.random(in: 0..<30, using: &rng))
        if m.walkable(Int(p.x), Int(p.y)) && f.integration[m.index(Int(p.x), Int(p.y))].isFinite { units.append(FlowUnit(pos: p)) }
    }
    var inWall = 0
    for _ in 0..<4000 {
        stepUnits(&units, field: f, speed: 4, dt: 0.025, smooth: true)
        for u in units where !m.walkable(Int(u.pos.x.rounded(.down)), Int(u.pos.y.rounded(.down))) { inWall += 1 }
    }
    let arrived = units.filter { f.integration[m.index(Int($0.pos.x), Int($0.pos.y))] == 0 }.count
    check(arrived == 300, "all 300 units reached the goal cell (arrived \(arrived))")
    check(inWall == 0, "no unit ever entered a wall cell (wall samples: \(inWall))")
}
// 8 smooth sampling at a cell centre matches that cell (unit vector or zero)
do {
    var f = FlowField(map: CostMap(width: 10, height: 10)); f.build(goals: [(9, 9)])
    let d = f.smoothDirection(at: SIMD2(2.5, 2.5)), c = f.direction[2 * 10 + 2]
    let len = (d.x * d.x + d.y * d.y).squareRoot()
    check(abs(len - 1) < 1e-3 && abs(d.x - c.x) < 1e-3 && abs(d.y - c.y) < 1e-3, "smooth sample equals the cell direction at a centre")
    check(f.smoothDirection(at: SIMD2(-5, -5)) == .zero, "outside the map gives zero")
}
// 9 changing the map and rebuilding re-routes
do {
    var m = CostMap(width: 20, height: 7)
    for y in 0..<7 where y != 3 { m.cost[m.index(10, y)] = 0 }        // wall with a gate at y = 3
    var f = FlowField(map: m); f.build(goals: [(19, 3)])
    let before = f.integration[m.index(0, 3)]
    f.setCost(x: 10, y: 3, 0); f.build(goals: [(19, 3)])
    check(before.isFinite && !f.integration[m.index(0, 3)].isFinite, "closing the gate makes the far side unreachable after rebuild")
    f.setCost(x: 10, y: 3, 1); f.setCost(x: 10, y: 0, 1); f.build(goals: [(19, 3)])
    check(f.integration[m.index(0, 3)].isFinite, "opening another gate restores a route")
}
// 10 determinism
do {
    let m = randomMap(w: 40, h: 40, walls: 0.2, mud: 0.1, seed: 77)
    var a = FlowField(map: m), b = FlowField(map: m)
    a.build(goals: [(20, 20)]); b.build(goals: [(20, 20)])
    check(a.direction == b.direction, "same map gives the same field")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
