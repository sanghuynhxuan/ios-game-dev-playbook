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

/// Per-cell entering cost. <= 0 is a wall, 1 is normal ground, 4 might be mud.
struct CostMap {
    let width: Int, height: Int
    var cost: [Float]
    init(width: Int, height: Int, fill: Float = 1) {
        self.width = width; self.height = height
        cost = [Float](repeating: fill, count: width * height)
    }
    @inline(__always) func index(_ x: Int, _ y: Int) -> Int { y * width + x }
    @inline(__always) func walkable(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height && cost[y * width + x] > 0 }
}

private struct Item { var c: Float; var node: Int32 }

/// One Dijkstra from the goal(s) fills `integration` (cheapest cost to reach a goal),
/// then every cell points at its cheapest neighbour. Any number of units can then
/// read their direction in O(1), no per-unit search.
struct FlowField {
    static let sqrt2: Float = 1.41421356
    private(set) var map: CostMap
    private(set) var integration: [Float]
    private(set) var direction: [SIMD2<Float>]
    private var heap: [Item] = []

    init(map: CostMap) {
        self.map = map
        integration = [Float](repeating: .infinity, count: map.width * map.height)
        direction = [SIMD2<Float>](repeating: .zero, count: map.width * map.height)
    }

    mutating func setCost(x: Int, y: Int, _ c: Float) { map.cost[map.index(x, y)] = c }

    private static let moves: [(Int, Int)] = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)]

    /// Neighbour step cost, or nil when the move is not allowed (wall, or diagonal that clips a corner).
    @inline(__always) private func stepCost(_ x: Int, _ y: Int, _ dx: Int, _ dy: Int) -> Float? {
        let nx = x + dx, ny = y + dy
        guard map.walkable(nx, ny) else { return nil }
        if dx != 0 && dy != 0 && !(map.walkable(x + dx, y) && map.walkable(x, y + dy)) { return nil }
        return map.cost[map.index(nx, ny)] * (dx != 0 && dy != 0 ? FlowField.sqrt2 : 1)
    }

    mutating func build(goals: [(Int, Int)]) {
        let w = map.width
        for i in 0..<integration.count { integration[i] = .infinity; direction[i] = .zero }
        heap.removeAll(keepingCapacity: true)
        for g in goals where map.walkable(g.0, g.1) {
            integration[map.index(g.0, g.1)] = 0
            push(Item(c: 0, node: Int32(map.index(g.0, g.1))))
        }
        while let it = pop() {
            let cur = Int(it.node)
            if it.c > integration[cur] { continue }
            let x = cur % w, y = cur / w
            // Walking neighbour -> cur pays the entering cost of cur, so that is the edge weight.
            for (dx, dy) in FlowField.moves {
                let nx = x + dx, ny = y + dy
                guard map.walkable(nx, ny), stepCost(nx, ny, -dx, -dy) != nil else { continue }
                let ni = map.index(nx, ny)
                let nc = it.c + map.cost[cur] * (dx != 0 && dy != 0 ? FlowField.sqrt2 : 1)
                if nc < integration[ni] { integration[ni] = nc; push(Item(c: nc, node: Int32(ni))) }
            }
        }
        // direction = towards the neighbour that minimises (step + its integration)
        for y in 0..<map.height {
            for x in 0..<w {
                let i = map.index(x, y)
                guard integration[i].isFinite, integration[i] > 0 else { continue }
                var best = Float.infinity, bd = SIMD2<Float>.zero
                for (dx, dy) in FlowField.moves {
                    guard let step = stepCost(x, y, dx, dy) else { continue }
                    let total = step + integration[map.index(x + dx, y + dy)]
                    if total < best - 1e-5 { best = total; bd = SIMD2(Float(dx), Float(dy)) }
                }
                let l = (bd.x * bd.x + bd.y * bd.y).squareRoot()
                direction[i] = l > 0 ? bd / l : .zero
            }
        }
    }

    /// Cell the world position falls in (cell size 1, cell (0,0) covers 0..<1).
    func cellDirection(at p: SIMD2<Float>) -> SIMD2<Float> {
        let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down))
        guard x >= 0, y >= 0, x < map.width, y < map.height else { return .zero }
        return direction[map.index(x, y)]
    }

    /// Bilinear blend of the four surrounding cell-centre directions: removes the 8-way look.
    func smoothDirection(at p: SIMD2<Float>) -> SIMD2<Float> {
        let fx = p.x - 0.5, fy = p.y - 0.5
        let x0 = Int(fx.rounded(.down)), y0 = Int(fy.rounded(.down))
        let tx = fx - Float(x0), ty = fy - Float(y0)
        func d(_ x: Int, _ y: Int) -> SIMD2<Float> {
            guard x >= 0, y >= 0, x < map.width, y < map.height else { return .zero }
            return direction[map.index(x, y)]
        }
        let top = d(x0, y0) * (1 - tx) + d(x0 + 1, y0) * tx
        let bot = d(x0, y0 + 1) * (1 - tx) + d(x0 + 1, y0 + 1) * tx
        let v = top * (1 - ty) + bot * ty
        let l = (v.x * v.x + v.y * v.y).squareRoot()
        return l > 1e-4 ? v / l : .zero
    }

    // MARK: tiny binary heap
    private mutating func push(_ it: Item) {
        heap.append(it); var i = heap.count - 1
        while i > 0 { let p = (i - 1) / 2; if heap[i].c < heap[p].c { heap.swapAt(i, p); i = p } else { break } }
    }
    private mutating func pop() -> Item? {
        guard !heap.isEmpty else { return nil }
        let top = heap[0]; let last = heap.removeLast()
        if !heap.isEmpty {
            heap[0] = last; var i = 0
            while true {
                let l = 2 * i + 1, r = l + 1; var m = i
                if l < heap.count && heap[l].c < heap[m].c { m = l }
                if r < heap.count && heap[r].c < heap[m].c { m = r }
                if m == i { break }
                heap.swapAt(i, m); i = m
            }
        }
        return top
    }
}

struct FlowUnit { var pos: SIMD2<Float> }

/// Move every unit one step along the field. Smooth sampling can point slightly into a wall
/// next to a corner, so if the smooth step would land in a wall we fall back to the exact cell direction.
func stepUnits(_ units: inout [FlowUnit], field: FlowField, speed: Float, dt: Float, smooth: Bool) {
    for i in 0..<units.count {
        var np = units[i].pos + (smooth ? field.smoothDirection(at: units[i].pos) : field.cellDirection(at: units[i].pos)) * speed * dt
        if smooth && !field.map.walkable(Int(np.x.rounded(.down)), Int(np.y.rounded(.down))) {
            np = units[i].pos + field.cellDirection(at: units[i].pos) * speed * dt
        }
        units[i].pos = np
    }
}
