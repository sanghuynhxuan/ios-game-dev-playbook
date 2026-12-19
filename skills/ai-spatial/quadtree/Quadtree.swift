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

struct Rect {
    var minX: Float, minY: Float, maxX: Float, maxY: Float
    func contains(_ p: SIMD2<Float>) -> Bool { p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY }
    func intersects(_ o: Rect) -> Bool { !(o.minX > maxX || o.maxX < minX || o.minY > maxY || o.maxY < minY) }
    /// Squared distance from a point to the rectangle (0 when inside).
    func distSq(to p: SIMD2<Float>) -> Float {
        let dx = max(minX - p.x, 0, p.x - maxX), dy = max(minY - p.y, 0, p.y - maxY)
        return dx * dx + dy * dy
    }
}

/// Point quadtree. Leaves hold up to `capacity` entries; a full leaf splits into 4 children,
/// up to `maxDepth`. Removing entries merges children back when they are all empty leaves
/// and their total fits in one leaf. Nodes live in flat arrays; freed child groups are reused.
struct Quadtree {
    struct Entry { var id: Int; var p: SIMD2<Float> }
    private struct Node {
        var bounds: Rect
        var depth: Int
        var firstChild: Int = -1          // index of 4 consecutive nodes, -1 for leaf
        var entries: [Entry] = []
    }
    let capacity: Int, maxDepth: Int
    private var nodes: [Node]
    private var freeGroups: [Int] = []
    private(set) var count = 0

    init(bounds: Rect, capacity: Int = 8, maxDepth: Int = 10) {
        self.capacity = capacity; self.maxDepth = maxDepth
        nodes = [Node(bounds: bounds, depth: 0)]
    }

    var liveNodeCount: Int { nodes.count - freeGroups.count * 4 }

    /// Returns false when the point is outside the root bounds.
    @discardableResult
    mutating func insert(id: Int, at p: SIMD2<Float>) -> Bool {
        guard nodes[0].bounds.contains(p) else { return false }
        var n = 0
        while nodes[n].firstChild >= 0 { n = child(of: n, containing: p) }
        nodes[n].entries.append(Entry(id: id, p: p))
        count += 1
        if nodes[n].entries.count > capacity && nodes[n].depth < maxDepth { split(n) }
        return true
    }

    /// Removes the entry with this id. Pass the position it was inserted with (that is how the tree finds it).
    @discardableResult
    mutating func remove(id: Int, at p: SIMD2<Float>) -> Bool {
        guard nodes[0].bounds.contains(p) else { return false }
        var path = [0]
        var n = 0
        while nodes[n].firstChild >= 0 { n = child(of: n, containing: p); path.append(n) }
        guard let k = nodes[n].entries.firstIndex(where: { $0.id == id }) else { return false }
        nodes[n].entries.remove(at: k)
        count -= 1
        // merge upwards while all four children are empty-or-small leaves
        for parent in path.dropLast().reversed() {
            let f = nodes[parent].firstChild
            var total = 0
            for c in f..<(f + 4) {
                if nodes[c].firstChild >= 0 { return true }
                total += nodes[c].entries.count
            }
            if total > capacity { return true }
            var merged: [Entry] = []
            for c in f..<(f + 4) { merged += nodes[c].entries; nodes[c].entries = [] }
            nodes[parent].entries = merged
            nodes[parent].firstChild = -1
            freeGroups.append(f)
        }
        return true
    }

    func query(rect: Rect, _ visit: (Int) -> Void) {
        var stack = [0]
        while let n = stack.popLast() {
            guard nodes[n].bounds.intersects(rect) else { continue }
            if nodes[n].firstChild >= 0 {
                for c in nodes[n].firstChild..<(nodes[n].firstChild + 4) { stack.append(c) }
            } else {
                for e in nodes[n].entries where rect.contains(e.p) { visit(e.id) }
            }
        }
    }

    func query(center: SIMD2<Float>, radius: Float, _ visit: (Int) -> Void) {
        let r2 = radius * radius
        var stack = [0]
        while let n = stack.popLast() {
            guard nodes[n].bounds.distSq(to: center) <= r2 else { continue }
            if nodes[n].firstChild >= 0 {
                for c in nodes[n].firstChild..<(nodes[n].firstChild + 4) { stack.append(c) }
            } else {
                for e in nodes[n].entries {
                    let d = e.p - center
                    if d.x * d.x + d.y * d.y <= r2 { visit(e.id) }
                }
            }
        }
    }

    /// Bounds of all leaves, for drawing.
    func leafBounds() -> [Rect] {
        var out: [Rect] = []; var stack = [0]
        while let n = stack.popLast() {
            if nodes[n].firstChild >= 0 { for c in nodes[n].firstChild..<(nodes[n].firstChild + 4) { stack.append(c) } }
            else { out.append(nodes[n].bounds) }
        }
        return out
    }

    // MARK: internals
    private func child(of n: Int, containing p: SIMD2<Float>) -> Int {
        let b = nodes[n].bounds
        let mx = (b.minX + b.maxX) * 0.5, my = (b.minY + b.maxY) * 0.5
        return nodes[n].firstChild + (p.x >= mx ? 1 : 0) + (p.y >= my ? 2 : 0)
    }

    private mutating func split(_ n: Int) {
        let b = nodes[n].bounds
        let mx = (b.minX + b.maxX) * 0.5, my = (b.minY + b.maxY) * 0.5
        let d = nodes[n].depth + 1
        let rects = [Rect(minX: b.minX, minY: b.minY, maxX: mx, maxY: my), Rect(minX: mx, minY: b.minY, maxX: b.maxX, maxY: my),
                     Rect(minX: b.minX, minY: my, maxX: mx, maxY: b.maxY), Rect(minX: mx, minY: my, maxX: b.maxX, maxY: b.maxY)]
        let first: Int
        if let g = freeGroups.popLast() {
            first = g
            for i in 0..<4 { nodes[g + i] = Node(bounds: rects[i], depth: d) }
        } else {
            first = nodes.count
            for i in 0..<4 { nodes.append(Node(bounds: rects[i], depth: d)) }
        }
        let old = nodes[n].entries
        nodes[n].entries = []
        nodes[n].firstChild = first
        for e in old {
            let c = child(of: n, containing: e.p)
            nodes[c].entries.append(e)
        }
        // all points may land in one child: split again (bounded by maxDepth)
        for c in first..<(first + 4) where nodes[c].entries.count > capacity && nodes[c].depth < maxDepth { split(c) }
    }
}
