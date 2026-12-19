import Foundation

/// Small deterministic RNG (SplitMix64). Pass your own seed for repeatable runs.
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

/// Uniform grid broad phase, rebuilt from scratch every frame with a counting sort.
/// Items are identified by their index in the array passed to `rebuild`.
/// Positions outside the world are clamped into the border cells (they are never lost).
struct SpatialHashGrid {
    let minX: Float, minY: Float
    let cellSize: Float
    let cols: Int, rows: Int
    private let invCell: Float
    private(set) var positions: [SIMD2<Float>] = []
    private var cellStart: [Int32]      // cols*rows + 1 prefix sums
    private var cellItems: [Int32]      // item ids grouped by cell
    private var cursor: [Int32]         // scratch for the fill pass

    init(minX: Float = 0, minY: Float = 0, width: Float, height: Float, cellSize: Float) {
        precondition(cellSize > 0 && width > 0 && height > 0)
        self.minX = minX; self.minY = minY; self.cellSize = cellSize
        invCell = 1 / cellSize
        cols = max(1, Int((width * invCell).rounded(.up)))
        rows = max(1, Int((height * invCell).rounded(.up)))
        cellStart = [Int32](repeating: 0, count: cols * rows + 1)
        cursor = [Int32](repeating: 0, count: cols * rows)
        cellItems = []
    }

    @inline(__always) private func cx(_ x: Float) -> Int {
        min(cols - 1, max(0, Int(((x - minX) * invCell).rounded(.down))))
    }
    @inline(__always) private func cy(_ y: Float) -> Int {
        min(rows - 1, max(0, Int(((y - minY) * invCell).rounded(.down))))
    }

    /// O(n): count, prefix sum, scatter. Reuses all buffers, no allocation once warm.
    mutating func rebuild(_ pts: [SIMD2<Float>]) {
        positions.removeAll(keepingCapacity: true)
        positions.append(contentsOf: pts)
        let cells = cols * rows
        for i in 0...cells { cellStart[i] = 0 }
        for p in pts { cellStart[cy(p.y) * cols + cx(p.x) + 1] += 1 }
        for i in 0..<cells { cellStart[i + 1] += cellStart[i] }
        for i in 0..<cells { cursor[i] = cellStart[i] }
        if cellItems.count != pts.count {
            cellItems = [Int32](repeating: 0, count: pts.count)
        }
        for (i, p) in pts.enumerated() {
            let c = cy(p.y) * cols + cx(p.x)
            cellItems[Int(cursor[c])] = Int32(i)
            cursor[c] += 1
        }
    }

    /// Calls `visit` for every item whose true position is within `radius` of `center`.
    func query(center: SIMD2<Float>, radius: Float, _ visit: (Int32) -> Void) {
        let r2 = radius * radius
        let x0 = cx(center.x - radius), x1 = cx(center.x + radius)
        let y0 = cy(center.y - radius), y1 = cy(center.y + radius)
        for y in y0...y1 {
            for x in x0...x1 {
                let c = y * cols + x
                var k = Int(cellStart[c])
                let end = Int(cellStart[c + 1])
                while k < end {
                    let id = cellItems[k]
                    let d = positions[Int(id)] - center
                    if d.x * d.x + d.y * d.y <= r2 { visit(id) }
                    k += 1
                }
            }
        }
    }

    /// Visits each unordered pair (i < j) closer than `radius` exactly once.
    func forEachPair(radius: Float, _ visit: (Int32, Int32) -> Void) {
        for i in 0..<positions.count {
            let p = positions[i]
            query(center: p, radius: radius) { j in
                if Int(j) > i { visit(Int32(i), j) }
            }
        }
    }
}

/// The O(n^2) reference used by tests and the benchmark.
func naivePairCount(_ pts: [SIMD2<Float>], radius: Float) -> Int {
    var n = 0
    let r2 = radius * radius
    for i in 0..<pts.count {
        for j in (i + 1)..<pts.count {
            let d = pts[i] - pts[j]
            if d.x * d.x + d.y * d.y <= r2 { n += 1 }
        }
    }
    return n
}
