import Foundation
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); failures += 1 } }
func cellsEqual(_ a: [(Int, Int)], _ b: [(Int, Int)]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { $0 == $1 } }

func demoGrid() -> WallGrid {
    var g = WallGrid(width: 40, height: 30)
    for x in 0..<40 { g.set(x, 0); g.set(x, 29) }
    for y in 0..<30 { g.set(0, y); g.set(39, y) }
    for y in 4..<12 { g.set(18, y) }
    for y in 17..<26 { g.set(24, y) }
    for x in 26..<34 { g.set(x, 12) }
    for (x, y) in [(12, 8), (13, 8), (12, 9), (13, 9), (10, 20), (11, 20)] { g.set(x, y) }
    return g
}
if CommandLine.arguments.contains("--dump") {
    let g = demoGrid(); let o = Vec2(8.5, 14.5)
    let cone = VisionCone(facing: 0.15, fov: .pi / 2, range: 22)
    let vis = visibleCells(g, origin: o, cone: cone)
    print("grid \(g.width) \(g.height)")
    print("wall " + g.wall.map { $0 ? "1" : "0" }.joined())
    print("vis " + vis.map { $0 ? "1" : "0" }.joined())
    print("obs \(o.x) \(o.y) \(cone.facing) \(cone.fov) \(cone.range)")
    // target walks along a path; perception with 5 s memory
    var p = Perception(); var pos = Vec2(14, 7)
    for i in 0..<70 {
        pos = i < 25 ? Vec2(12 + Float(i) * 0.4, 13 + Float(i) * 0.3) : Vec2(22 + min(Float(i - 25), 20) * 0.4, 20.5)
        let see = canSee(g, origin: o, cone: cone, target: pos)
        p.update(dt: 0.25, sees: see, targetPos: pos)
        print("t \(pos.x) \(pos.y) \(p.state) \(p.lastSeen.map { "\($0.x) \($0.y)" } ?? "none")")
    }
    exit(0)
}

// 1 straight line
do {
    let g = WallGrid(width: 10, height: 10)
    let r = raycast(g, from: Vec2(0.5, 0.5), to: Vec2(3.5, 0.5))
    check(!r.blocked && cellsEqual(r.cells, [(0, 0), (1, 0), (2, 0), (3, 0)]), "horizontal ray visits 4 cells in order")
}
// 2 exact diagonal through corners: x first on ties
do {
    let g = WallGrid(width: 10, height: 10)
    let r = raycast(g, from: Vec2(0.5, 0.5), to: Vec2(2.5, 2.5))
    check(cellsEqual(r.cells, [(0, 0), (1, 0), (1, 1), (2, 1), (2, 2)]), "corner crossing steps x then y: \(r.cells)")
}
// 3 blocked, ray ends at the wall
do {
    var g = WallGrid(width: 10, height: 10); g.set(5, 2)
    let r = raycast(g, from: Vec2(1.5, 2.5), to: Vec2(8.5, 2.5))
    check(r.blocked && r.cells.last! == (5, 2) && r.cells.count == 5, "ray stops at the first wall cell (\(r.cells.count) cells)")
}
// 4 same cell, start inside wall
do {
    var g = WallGrid(width: 5, height: 5); g.set(2, 2)
    check(!raycast(g, from: Vec2(2.2, 2.2), to: Vec2(2.8, 2.6)).blocked, "same cell is not blocked even if it is a wall")
    check(raycast(g, from: Vec2(2.5, 2.5), to: Vec2(4.5, 2.5)).blocked == false, "the start cell never blocks")
}
// 5 DDA matches dense sampling on random segments
do {
    let g = WallGrid(width: 30, height: 30); var rng = SplitMix64(seed: 4); var bad = 0
    for _ in 0..<500 {
        let a = Vec2(Float.random(in: 0.01..<29.9, using: &rng), Float.random(in: 0.01..<29.9, using: &rng))
        let b = Vec2(Float.random(in: 0.01..<29.9, using: &rng), Float.random(in: 0.01..<29.9, using: &rng))
        let dda = Set(raycast(g, from: a, to: b).cells.map { $0.0 * 100 + $0.1 })
        for i in 0...2000 {
            let p = a + (b - a) * (Float(i) / 2000)
            if !dda.contains(Int(p.x) * 100 + Int(p.y)) { bad += 1 }
        }
    }
    check(bad == 0, "every cell touched by a densely sampled segment is in the DDA list (missing \(bad))")
}
// 6 cone
do {
    let cone = VisionCone(facing: 0, fov: .pi / 2, range: 10), o = Vec2(0, 0)
    check(cone.contains(origin: o, target: Vec2(5, 0)) && cone.contains(origin: o, target: Vec2(5, 4.9)), "inside the cone")
    check(!cone.contains(origin: o, target: Vec2(5, 5.5)) && !cone.contains(origin: o, target: Vec2(-5, 0)), "outside the angle")
    check(!cone.contains(origin: o, target: Vec2(10.5, 0)), "outside the range")
    let back = VisionCone(facing: .pi, fov: .pi / 2, range: 10)
    check(back.contains(origin: o, target: Vec2(-5, 1)) && back.contains(origin: o, target: Vec2(-5, -1)), "angle wrap around +-pi works")
}
// 7 walls block sight
do {
    var g = WallGrid(width: 20, height: 10); let cone = VisionCone(facing: 0, fov: .pi, range: 30)
    check(canSee(g, origin: Vec2(1.5, 5.5), cone: cone, target: Vec2(15.5, 5.5)), "clear line: seen")
    g.set(8, 5)
    check(!canSee(g, origin: Vec2(1.5, 5.5), cone: cone, target: Vec2(15.5, 5.5)), "wall in between: not seen")
    check(canSee(g, origin: Vec2(1.5, 5.5), cone: cone, target: Vec2(15.5, 8.5)), "target off the wall line: seen")
}
// 8 memory
do {
    var p = Perception(); p.memorySeconds = 5
    check(p.state == .unaware && p.lastSeen == nil, "starts unaware")
    p.update(dt: 0.1, sees: true, targetPos: Vec2(3, 4))
    check(p.state == .seeing && p.lastSeen == Vec2(3, 4), "seeing stores the position")
    for _ in 0..<40 { p.update(dt: 0.1, sees: false, targetPos: Vec2(50, 50)) }
    check(p.state == .searching && p.lastSeen == Vec2(3, 4), "after 4 s unseen: searching at the OLD position, not the real one")
    for _ in 0..<15 { p.update(dt: 0.1, sees: false, targetPos: Vec2(50, 50)) }
    check(p.state == .unaware && p.lastSeen == nil, "after more than 5 s: forgets")
    p.update(dt: 0.1, sees: true, targetPos: Vec2(9, 9))
    check(p.state == .seeing, "sees again: back to seeing")
}
// 9 visibility map
do {
    var g = WallGrid(width: 20, height: 11); for y in 3..<8 { g.set(10, y) }
    let cone = VisionCone(facing: 0, fov: 2 * .pi - 0.01, range: 30)
    let v = visibleCells(g, origin: Vec2(3.5, 5.5), cone: cone)
    check(v[5 * 20 + 7] && !v[5 * 20 + 14], "cell in front of the wall visible, directly behind it hidden")
    check(v[0 * 20 + 14], "cell beyond the top of the wall is visible")
    let narrow = visibleCells(g, origin: Vec2(3.5, 5.5), cone: VisionCone(facing: 0, fov: 0.3, range: 30))
    check(!narrow[9 * 20 + 6] && narrow.filter { $0 }.count < v.filter { $0 }.count, "a narrow cone sees fewer cells")
}
// 10 leaving the map is blocked, determinism
do {
    let g = WallGrid(width: 5, height: 5)
    check(raycast(g, from: Vec2(2.5, 2.5), to: Vec2(9.5, 2.5)).blocked, "outside the grid counts as wall")
    let gg = demoGrid(); var rng = SplitMix64(seed: 2)
    func run() -> Int { var r = rng; var n = 0
        for _ in 0..<1000 { let a = Vec2(Float.random(in: 1..<39, using: &r), Float.random(in: 1..<29, using: &r)), b = Vec2(Float.random(in: 1..<39, using: &r), Float.random(in: 1..<29, using: &r)); if hasLineOfSight(gg, from: a, to: b) { n += 1 } }
        return n }
    let a = run(); rng = SplitMix64(seed: 2)
    check(a == run() && a > 100 && a < 900, "1000 random rays: deterministic, a mix of blocked and clear (\(a) clear)")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
