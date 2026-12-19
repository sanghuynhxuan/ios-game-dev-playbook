import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); failures += 1 } }

let world = Rect(minX: 0, minY: 0, maxX: 100, maxY: 100)
func pts(_ n: Int, seed: UInt64) -> [SIMD2<Float>] {
    var rng = SplitMix64(seed: seed)
    return (0..<n).map { _ in SIMD2(Float.random(in: 0...100, using: &rng), Float.random(in: 0...100, using: &rng)) }
}
func rectHits(_ q: Quadtree, _ r: Rect) -> [Int] { var o: [Int] = []; q.query(rect: r) { o.append($0) }; return o.sorted() }
func circleHits(_ q: Quadtree, _ c: SIMD2<Float>, _ r: Float) -> [Int] { var o: [Int] = []; q.query(center: c, radius: r) { o.append($0) }; return o.sorted() }

if CommandLine.arguments.contains("--dump") {
    // clustered points make the subdivision interesting
    var rng = SplitMix64(seed: 4)
    var q = Quadtree(bounds: world, capacity: 4)
    var all: [SIMD2<Float>] = []
    for i in 0..<350 {
        let cl = i % 3
        let c: SIMD2<Float> = cl == 0 ? SIMD2(25, 70) : (cl == 1 ? SIMD2(70, 30) : SIMD2(50, 50))
        let s: Float = cl == 2 ? 30 : 9
        let p = SIMD2(min(100, max(0, c.x + Float.random(in: -s...s, using: &rng))), min(100, max(0, c.y + Float.random(in: -s...s, using: &rng))))
        q.insert(id: i, at: p); all.append(p)
    }
    for r in q.leafBounds() { print("leaf \(r.minX) \(r.minY) \(r.maxX) \(r.maxY)") }
    for p in all { print("p \(p.x) \(p.y)") }
    print("query 10 55 40 85")
    exit(0)
}

// 1 rect query equals brute force
do {
    let P = pts(3000, seed: 1)
    var q = Quadtree(bounds: world)
    for (i, p) in P.enumerated() { q.insert(id: i, at: p) }
    var rng = SplitMix64(seed: 2); var ok = true
    for _ in 0..<150 {
        let x = Float.random(in: 0..<90, using: &rng), y = Float.random(in: 0..<90, using: &rng)
        let r = Rect(minX: x, minY: y, maxX: x + Float.random(in: 0...30, using: &rng), maxY: y + Float.random(in: 0...30, using: &rng))
        let brute = P.enumerated().filter { r.contains($0.element) }.map { $0.offset }
        if rectHits(q, r) != brute { ok = false }
    }
    check(ok, "rect query equals brute force (150 queries)")
    check(q.count == 3000, "count is 3000")
}
// 2 circle query equals brute force
do {
    let P = pts(2000, seed: 3)
    var q = Quadtree(bounds: world, capacity: 4)
    for (i, p) in P.enumerated() { q.insert(id: i, at: p) }
    var rng = SplitMix64(seed: 5); var ok = true
    for _ in 0..<150 {
        let c = SIMD2(Float.random(in: -10...110, using: &rng), Float.random(in: -10...110, using: &rng))
        let r = Float.random(in: 1...25, using: &rng)
        let brute = P.enumerated().filter { let d = $0.element - c; return d.x * d.x + d.y * d.y <= r * r }.map { $0.offset }
        if circleHits(q, c, r) != brute { ok = false }
    }
    check(ok, "circle query equals brute force, including centres outside the world")
}
// 3 remove half, queries still right
do {
    let P = pts(2000, seed: 6)
    var q = Quadtree(bounds: world, capacity: 4)
    for (i, p) in P.enumerated() { q.insert(id: i, at: p) }
    var kept: [Int] = []
    for (i, p) in P.enumerated() { if i % 2 == 0 { check(q.remove(id: i, at: p), "remove \(i)") } else { kept.append(i) } }
    check(q.count == 1000, "count after removing half is 1000")
    check(rectHits(q, world) == kept, "after removal the full-world query returns only kept ids")
}
// 4 removing everything merges back to the root
do {
    let P = pts(1500, seed: 7)
    var q = Quadtree(bounds: world, capacity: 4)
    for (i, p) in P.enumerated() { q.insert(id: i, at: p) }
    let peak = q.liveNodeCount
    for (i, p) in P.enumerated() { q.remove(id: i, at: p) }
    check(peak > 100, "tree grew while full (nodes: \(peak))")
    check(q.liveNodeCount == 1, "tree merged back to a single root (nodes: \(q.liveNodeCount))")
}
// 5 freed node groups are reused
do {
    var q = Quadtree(bounds: world, capacity: 2)
    let P = pts(200, seed: 8)
    for round in 0..<5 {
        for (i, p) in P.enumerated() { q.insert(id: i + round * 1000, at: p) }
        for (i, p) in P.enumerated() { q.remove(id: i + round * 1000, at: p) }
    }
    check(q.liveNodeCount == 1, "repeated fill and empty keeps tree small")
}
// 6 identical points do not recurse forever
do {
    var q = Quadtree(bounds: world, capacity: 4, maxDepth: 8)
    for i in 0..<100 { q.insert(id: i, at: SIMD2(33, 33)) }
    check(circleHits(q, SIMD2(33, 33), 0.5).count == 100, "100 identical points stored at max depth")
}
// 7 out of bounds insert rejected
do {
    var q = Quadtree(bounds: world)
    check(!q.insert(id: 1, at: SIMD2(-1, 5)), "insert outside bounds returns false")
    check(q.count == 0, "count unchanged by rejected insert")
}
// 8 removing unknown id returns false
do {
    var q = Quadtree(bounds: world, capacity: 1)
    q.insert(id: 1, at: SIMD2(10, 10)); q.insert(id: 3, at: SIMD2(90, 90)); q.insert(id: 4, at: SIMD2(10, 90))
    check(!q.remove(id: 2, at: SIMD2(10, 10)), "unknown id not removed")
    check(!q.remove(id: 1, at: SIMD2(80, 80)), "wrong position not found (tree needs the insert position)")
    check(q.remove(id: 1, at: SIMD2(10, 10)), "correct id and position removed")
}
// 9 points on the split line are found
do {
    var q = Quadtree(bounds: world, capacity: 1)
    q.insert(id: 0, at: SIMD2(50, 50)); q.insert(id: 1, at: SIMD2(50, 10)); q.insert(id: 2, at: SIMD2(10, 50))
    check(rectHits(q, Rect(minX: 49, minY: 49, maxX: 51, maxY: 51)) == [0], "point exactly on the midpoint found")
    check(rectHits(q, world) == [0, 1, 2], "all three boundary points found")
}
// 10 move = remove + insert
do {
    var q = Quadtree(bounds: world)
    q.insert(id: 5, at: SIMD2(10, 10))
    q.remove(id: 5, at: SIMD2(10, 10)); q.insert(id: 5, at: SIMD2(90, 90))
    check(circleHits(q, SIMD2(10, 10), 5).isEmpty && circleHits(q, SIMD2(90, 90), 5) == [5], "moved entity found only at its new place")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
