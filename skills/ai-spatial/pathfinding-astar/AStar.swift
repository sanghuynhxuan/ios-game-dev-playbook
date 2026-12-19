import Foundation

struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Grid of per-cell entering costs. cost <= 0 means blocked, 1 is normal ground, 3 might be mud.
struct CostGrid {
    let width: Int, height: Int
    var cost: [Float]
    init(width: Int, height: Int, fill: Float = 1) {
        self.width = width; self.height = height
        cost = [Float](repeating: fill, count: width * height)
    }
    @inline(__always) func index(_ x: Int, _ y: Int) -> Int { y * width + x }
    @inline(__always) func inside(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height }
    @inline(__always) func walkable(_ x: Int, _ y: Int) -> Bool { inside(x, y) && cost[y * width + x] > 0 }
}

enum Heuristic { case zero, manhattan, chebyshev, euclidean, octile }
enum DiagonalRule {
    case never            // 4-connected
    case noCornerCutting  // diagonal only if both side cells are walkable (safe default)
    case ifEitherFree     // diagonal allowed if at least one side cell is walkable (squeezes past one corner)
    case throughGaps      // diagonal always allowed (units slip between two diagonal walls: usually a bug)
}
enum TieBreak { case fifo, preferDeeper }

struct PathResult {
    var path: [Int]            // cell indices from start to goal (empty if none)
    var cost: Float
    var expanded: Int          // nodes popped and processed (closed set size)
    var closed: [Bool]
    var open: [Int]            // cells still in the open set when the search ended
}

private struct HeapEntry { var f: Float; var g: Float; var seq: Int32; var node: Int32 }

/// Binary min-heap with lazy deletion (duplicates allowed, stale ones are skipped on pop).
private struct Heap {
    var a: [HeapEntry] = []
    let deeperFirst: Bool
    init(deeperFirst: Bool) { self.deeperFirst = deeperFirst }
    @inline(__always) func less(_ x: HeapEntry, _ y: HeapEntry) -> Bool {
        if abs(x.f - y.f) > 1e-4 { return x.f < y.f }
        if deeperFirst && abs(x.g - y.g) > 1e-4 { return x.g > y.g }   // equal f: the one closer to the goal
        return x.seq < y.seq
    }
    mutating func push(_ e: HeapEntry) {
        a.append(e); var i = a.count - 1
        while i > 0 { let p = (i - 1) / 2; if less(a[i], a[p]) { a.swapAt(i, p); i = p } else { break } }
    }
    mutating func pop() -> HeapEntry? {
        guard !a.isEmpty else { return nil }
        let top = a[0]; let last = a.removeLast()
        if !a.isEmpty {
            a[0] = last; var i = 0
            while true {
                let l = 2 * i + 1, r = l + 1; var m = i
                if l < a.count && less(a[l], a[m]) { m = l }
                if r < a.count && less(a[r], a[m]) { m = r }
                if m == i { break }
                a.swapAt(i, m); i = m
            }
        }
        return top
    }
}

struct AStar {
    var heuristic: Heuristic = .octile
    var diagonals: DiagonalRule = .noCornerCutting
    var tieBreak: TieBreak = .preferDeeper
    /// 1.0 keeps optimal paths. Above 1 is faster but paths may be up to `weight` times longer.
    var weight: Float = 1

    static let sqrt2: Float = 1.41421356

    func h(_ x: Int, _ y: Int, _ gx: Int, _ gy: Int) -> Float {
        let dx = Float(abs(x - gx)), dy = Float(abs(y - gy))
        switch heuristic {
        case .zero: return 0
        case .manhattan: return dx + dy
        case .chebyshev: return max(dx, dy)
        case .euclidean: return (dx * dx + dy * dy).squareRoot()
        case .octile: return (dx + dy) + (AStar.sqrt2 - 2) * min(dx, dy)
        }
    }

    func findPath(_ grid: CostGrid, from s: (Int, Int), to g: (Int, Int)) -> PathResult? {
        guard grid.walkable(s.0, s.1), grid.walkable(g.0, g.1) else { return nil }
        let n = grid.width * grid.height
        var gScore = [Float](repeating: .infinity, count: n)
        var parent = [Int32](repeating: -1, count: n)
        var closed = [Bool](repeating: false, count: n)
        var heap = Heap(deeperFirst: tieBreak == .preferDeeper)
        var seq: Int32 = 0
        let si = grid.index(s.0, s.1), gi = grid.index(g.0, g.1)
        gScore[si] = 0
        heap.push(HeapEntry(f: weight * h(s.0, s.1, g.0, g.1), g: 0, seq: 0, node: Int32(si)))
        var expanded = 0
        let moves: [(Int, Int)] = diagonals == .never
            ? [(1, 0), (-1, 0), (0, 1), (0, -1)]
            : [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)]
        while let e = heap.pop() {
            let cur = Int(e.node)
            if closed[cur] || e.g > gScore[cur] + 1e-5 { continue }   // stale duplicate
            closed[cur] = true; expanded += 1
            if cur == gi { break }
            let cx = cur % grid.width, cy = cur / grid.width
            for (dx, dy) in moves {
                let nx = cx + dx, ny = cy + dy
                guard grid.walkable(nx, ny) else { continue }
                let diag = dx != 0 && dy != 0
                if diag {
                    let a = grid.walkable(cx + dx, cy), b = grid.walkable(cx, cy + dy)
                    switch diagonals {
                    case .noCornerCutting: if !(a && b) { continue }
                    case .ifEitherFree: if !(a || b) { continue }
                    default: break
                    }
                }
                let ni = grid.index(nx, ny)
                if closed[ni] { continue }
                let step = grid.cost[ni] * (diag ? AStar.sqrt2 : 1)
                let ng = gScore[cur] + step
                if ng < gScore[ni] {
                    gScore[ni] = ng; parent[ni] = Int32(cur); seq += 1
                    heap.push(HeapEntry(f: ng + weight * h(nx, ny, g.0, g.1), g: ng, seq: seq, node: Int32(ni)))
                }
            }
        }
        var open: [Int] = []
        for i in 0..<n where gScore[i].isFinite && !closed[i] { open.append(i) }
        guard gScore[gi].isFinite else { return nil }
        var path = [gi]; var c = gi
        while parent[c] >= 0 { c = Int(parent[c]); path.append(c) }
        path.reverse()
        return PathResult(path: path, cost: gScore[gi], expanded: expanded, closed: closed, open: open)
    }
}

/// Random map helper shared by tests and the renderer.
func randomGrid(width: Int, height: Int, wallChance: Double, mudChance: Double, seed: UInt64) -> CostGrid {
    var rng = SplitMix64(seed: seed)
    var g = CostGrid(width: width, height: height)
    for i in 0..<(width * height) {
        let r = Double.random(in: 0..<1, using: &rng)
        if r < wallChance { g.cost[i] = 0 } else if r < wallChance + mudChance { g.cost[i] = 4 }
    }
    return g
}
