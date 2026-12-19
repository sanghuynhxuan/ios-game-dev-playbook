import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) {
    if !ok { print("FAIL: \(msg)"); failures += 1 }
}
func randomPoints(_ n: Int, size: Float, seed: UInt64) -> [SIMD2<Float>] {
    var rng = SplitMix64(seed: seed)
    return (0..<n).map { _ in SIMD2(Float.random(in: 0..<size, using: &rng), Float.random(in: 0..<size, using: &rng)) }
}
func bruteQuery(_ pts: [SIMD2<Float>], _ c: SIMD2<Float>, _ r: Float) -> [Int32] {
    var out: [Int32] = []
    for (i, p) in pts.enumerated() {
        let d = p - c
        if d.x * d.x + d.y * d.y <= r * r { out.append(Int32(i)) }
    }
    return out
}
func gridQuery(_ g: SpatialHashGrid, _ c: SIMD2<Float>, _ r: Float) -> [Int32] {
    var out: [Int32] = []
    g.query(center: c, radius: r) { out.append($0) }
    return out.sorted()
}

// --dump: data for render.py
if CommandLine.arguments.contains("--dump") {
    let pts = randomPoints(260, size: 100, seed: 7)
    let c = SIMD2<Float>(52, 47)
    print("cell 10 world 100")
    print("query \(c.x) \(c.y) 14")
    for p in pts { print("p \(p.x) \(p.y)") }
    exit(0)
}

// --bench: measured timings
func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
if CommandLine.arguments.contains("--bench") {
    print("n, naive_ms, grid_rebuild_ms, grid_pairs_ms, pairs")
    for n in [1000, 2000, 5000, 10000, 20000] {
        let pts = randomPoints(n, size: 2000, seed: 1)
        let radius: Float = 12
        var grid = SpatialHashGrid(width: 2000, height: 2000, cellSize: radius)
        var tN = 1e9, tR = 1e9, tP = 1e9
        var pairsNaive = 0, pairsGrid = 0
        for _ in 0..<3 {
            var t = now(); pairsNaive = naivePairCount(pts, radius: radius); tN = min(tN, now() - t)
            t = now(); grid.rebuild(pts); tR = min(tR, now() - t)
            t = now(); var c = 0; grid.forEachPair(radius: radius) { _, _ in c += 1 }; pairsGrid = c; tP = min(tP, now() - t)
        }
        precondition(pairsNaive == pairsGrid)
        print("\(n), \(String(format: "%.3f", tN * 1000)), \(String(format: "%.3f", tR * 1000)), \(String(format: "%.3f", tP * 1000)), \(pairsGrid)")
    }
    exit(0)
}

// 1. radius query equals brute force
do {
    let pts = randomPoints(2000, size: 500, seed: 11)
    var g = SpatialHashGrid(width: 500, height: 500, cellSize: 20)
    g.rebuild(pts)
    var rng = SplitMix64(seed: 3)
    var ok = true
    for _ in 0..<200 {
        let c = SIMD2(Float.random(in: 0..<500, using: &rng), Float.random(in: 0..<500, using: &rng))
        let r = Float.random(in: 1..<60, using: &rng)
        if gridQuery(g, c, r) != bruteQuery(pts, c, r) { ok = false }
    }
    check(ok, "query matches brute force for 200 random queries (radius up to 3 cells)")
}
// 2. pair count equals naive
do {
    let pts = randomPoints(1500, size: 300, seed: 5)
    var g = SpatialHashGrid(width: 300, height: 300, cellSize: 15)
    g.rebuild(pts)
    var c = 0
    g.forEachPair(radius: 15) { _, _ in c += 1 }
    check(c == naivePairCount(pts, radius: 15), "pair count equals naive O(n^2)")
}
// 3. pairs are unique and ordered
do {
    let pts = randomPoints(300, size: 100, seed: 8)
    var g = SpatialHashGrid(width: 100, height: 100, cellSize: 10)
    g.rebuild(pts)
    var seen = Set<Int>(); var dup = false
    g.forEachPair(radius: 10) { a, b in
        let key = Int(a) * 1000 + Int(b)
        if seen.contains(key) || a >= b { dup = true }
        seen.insert(key)
    }
    check(!dup, "each pair reported once with i < j")
}
// 4. out of world points are clamped, not lost
do {
    let pts: [SIMD2<Float>] = [SIMD2(-50, -50), SIMD2(150, 150), SIMD2(50, 50)]
    var g = SpatialHashGrid(width: 100, height: 100, cellSize: 10)
    g.rebuild(pts)
    check(gridQuery(g, SIMD2(-50, -50), 5) == [0], "point left of the world is still found")
    check(gridQuery(g, SIMD2(150, 150), 5) == [1], "point right of the world is still found")
    check(gridQuery(g, SIMD2(-500, 900), 5).isEmpty, "query centre far outside returns nothing and does not crash")
}
// 5. empty grid
do {
    var g = SpatialHashGrid(width: 100, height: 100, cellSize: 10)
    g.rebuild([])
    check(gridQuery(g, SIMD2(10, 10), 50).isEmpty, "empty grid returns nothing")
}
// 6. rebuild after movement
do {
    var pts = randomPoints(500, size: 100, seed: 2)
    var g = SpatialHashGrid(width: 100, height: 100, cellSize: 10)
    g.rebuild(pts)
    for i in 0..<pts.count { pts[i] += SIMD2(7.5, -3.25) }
    g.rebuild(pts)
    let c = SIMD2<Float>(60, 40)
    check(gridQuery(g, c, 12) == bruteQuery(pts, c, 12), "query is correct after units moved and grid rebuilt")
}
// 7. non zero origin
do {
    let pts: [SIMD2<Float>] = [SIMD2(-95, -95), SIMD2(-5, -5), SIMD2(-50, -49)]
    var g = SpatialHashGrid(minX: -100, minY: -100, width: 100, height: 100, cellSize: 10)
    g.rebuild(pts)
    check(gridQuery(g, SIMD2(-50, -50), 3) == [2], "negative origin world works")
}
// 8. duplicates
do {
    let pts = [SIMD2<Float>](repeating: SIMD2(5, 5), count: 40)
    var g = SpatialHashGrid(width: 100, height: 100, cellSize: 10)
    g.rebuild(pts)
    check(gridQuery(g, SIMD2(5, 5), 0.1).count == 40, "40 items on the same spot are all returned")
}
// 9. no buffer growth when rebuilding the same count
do {
    var g = SpatialHashGrid(width: 1000, height: 1000, cellSize: 10)
    let a = randomPoints(3000, size: 1000, seed: 1)
    g.rebuild(a)
    let cap = g.positions.capacity
    for s in 2..<20 { g.rebuild(randomPoints(3000, size: 1000, seed: UInt64(s))) }
    check(g.positions.capacity == cap, "positions buffer capacity is stable across rebuilds")
}
// 10. determinism
do {
    func run() -> Int {
        let pts = randomPoints(800, size: 200, seed: 99)
        var g = SpatialHashGrid(width: 200, height: 200, cellSize: 10)
        g.rebuild(pts); var c = 0
        g.forEachPair(radius: 10) { _, _ in c += 1 }
        return c
    }
    check(run() == run(), "same seed gives the same pair count")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
