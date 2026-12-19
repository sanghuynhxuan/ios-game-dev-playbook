import Foundation

struct PCG32: RandomNumberGenerator {
    private var state: UInt64 = 0, inc: UInt64 = 0
    init(seed: UInt64, stream: UInt64 = 54) { inc = (stream << 1) | 1; _ = nextU32(); state &+= seed; _ = nextU32() }
    mutating func nextU32() -> UInt32 {
        let old = state; state = old &* 6364136223846793005 &+ inc
        let x = UInt32(truncatingIfNeeded: ((old >> 18) ^ old) >> 27), r = UInt32(truncatingIfNeeded: old >> 59)
        return (x >> r) | (x << ((~r &+ 1) & 31))
    }
    mutating func next() -> UInt64 { (UInt64(nextU32()) << 32) | UInt64(nextU32()) }
    mutating func unit() -> Double { Double(next() >> 11) * (1.0 / 9007199254740992.0) }
}

struct Grid {
    let w: Int, h: Int
    var wall: [Bool]                       // true = rock
    init(w: Int, h: Int, fill: Bool) { self.w = w; self.h = h; wall = Array(repeating: fill, count: w * h) }
    subscript(x: Int, y: Int) -> Bool {
        get { x < 0 || y < 0 || x >= w || y >= h ? true : wall[y * w + x] }     // outside the map counts as rock
        set { wall[y * w + x] = newValue }
    }
    var floorCount: Int { wall.filter { !$0 }.count }
}

struct CaveParams {
    var w = 64, h = 40
    var initialWall = 0.47      // chance a cell starts as rock
    var passes = 5
    var birth = 5               // a cell becomes rock when at least this many of its 3x3 block (itself included) are rock
    var minFloorShare = 0.25    // retry the seed if the largest cave is smaller than this
}

func noise(_ p: CaveParams, _ rng: inout PCG32) -> Grid {
    var g = Grid(w: p.w, h: p.h, fill: true)
    for y in 1..<(p.h - 1) { for x in 1..<(p.w - 1) { g[x, y] = rng.unit() < p.initialWall } }   // keep a solid border
    return g
}

func rockCount(_ g: Grid, _ x: Int, _ y: Int) -> Int {
    var n = 0
    for dy in -1...1 { for dx in -1...1 { if g[x + dx, y + dy] { n += 1 } } }      // 3x3 block, the cell itself included
    return n
}

/// One smoothing pass. Reads the old grid, writes a new one (never update in place).
func smooth(_ g: Grid, birth: Int) -> Grid {
    var out = g
    for y in 0..<g.h { for x in 0..<g.w { out[x, y] = rockCount(g, x, y) >= birth } }
    return out
}

/// Label connected floor regions (4-connected). Returns region id per cell (-1 for rock) and sizes.
func regions(_ g: Grid) -> (ids: [Int], sizes: [Int]) {
    var ids = [Int](repeating: -1, count: g.w * g.h), sizes: [Int] = []
    for sy in 0..<g.h { for sx in 0..<g.w where !g[sx, sy] && ids[sy * g.w + sx] < 0 {
        let id = sizes.count; var stack = [(sx, sy)], count = 0
        ids[sy * g.w + sx] = id
        while let (x, y) = stack.popLast() {
            count += 1
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = x + dx, ny = y + dy
                if !g[nx, ny] && ids[ny * g.w + nx] < 0 { ids[ny * g.w + nx] = id; stack.append((nx, ny)) }
            }
        }
        sizes.append(count)
    } }
    return (ids, sizes)
}

func keepLargest(_ g: Grid) -> Grid {
    let r = regions(g)
    guard let best = r.sizes.enumerated().max(by: { $0.element < $1.element })?.offset else { return g }
    var out = Grid(w: g.w, h: g.h, fill: true)
    for i in 0..<g.wall.count where r.ids[i] == best { out.wall[i] = false }
    return out
}

/// Full pipeline. Retries with the next seed if the cave came out too small. Returns the seed actually used.
func generateCave(_ p: CaveParams, seed: UInt64, stages: ((Int, Grid) -> Void)? = nil) -> (grid: Grid, usedSeed: UInt64) {
    var s = seed
    while true {
        var rng = PCG32(seed: s)
        var g = noise(p, &rng)
        stages?(0, g)
        for i in 1...p.passes { g = smooth(g, birth: p.birth); stages?(i, g) }
        let cave = keepLargest(g)
        if Double(cave.floorCount) / Double(p.w * p.h) >= p.minFloorShare { return (cave, s) }
        s &+= 1000
    }
}

/// Count rock/floor boundaries (a roughness measure: lower means smoother walls).
func edgeCount(_ g: Grid) -> Int {
    var n = 0
    for y in 0..<g.h { for x in 0..<g.w {
        if x + 1 < g.w && g[x, y] != g[x + 1, y] { n += 1 }
        if y + 1 < g.h && g[x, y] != g[x, y + 1] { n += 1 }
    } }
    return n
}
