import Foundation

typealias Vec2 = SIMD2<Float>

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

/// Wall grid, cell size 1, cell (x, y) covers x..<x+1, y..<y+1.
struct WallGrid {
    let width: Int, height: Int
    var wall: [Bool]
    init(width: Int, height: Int) { self.width = width; self.height = height; wall = [Bool](repeating: false, count: width * height) }
    func isWall(_ x: Int, _ y: Int) -> Bool { x < 0 || y < 0 || x >= width || y >= height || wall[y * width + x] }
    mutating func set(_ x: Int, _ y: Int, _ v: Bool = true) { wall[y * width + x] = v }
}

/// Grid traversal (Amanatides and Woo): visits every cell the segment from `a` to `b` passes through, in order.
/// Stops at the first wall (the wall cell is included in `cells`). The start cell is never treated as blocking,
/// so an agent standing next to a wall edge can still look.
/// When the ray passes exactly through a grid corner, it steps in x first, then y (documented, deterministic).
func raycast(_ g: WallGrid, from a: Vec2, to b: Vec2) -> (blocked: Bool, cells: [(Int, Int)]) {
    var x = Int(a.x.rounded(.down)), y = Int(a.y.rounded(.down))
    let ex = Int(b.x.rounded(.down)), ey = Int(b.y.rounded(.down))
    let d = b - a
    let stepX = d.x > 0 ? 1 : (d.x < 0 ? -1 : 0), stepY = d.y > 0 ? 1 : (d.y < 0 ? -1 : 0)
    let inf = Float.infinity
    var tMaxX = stepX == 0 ? inf : ((stepX > 0 ? Float(x + 1) : Float(x)) - a.x) / d.x
    var tMaxY = stepY == 0 ? inf : ((stepY > 0 ? Float(y + 1) : Float(y)) - a.y) / d.y
    let tDeltaX = stepX == 0 ? inf : Float(stepX) / d.x, tDeltaY = stepY == 0 ? inf : Float(stepY) / d.y
    var cells = [(x, y)]
    var guardSteps = 0
    while !(x == ex && y == ey) && guardSteps < 10_000 {
        guardSteps += 1
        if tMaxX <= tMaxY { x += stepX; tMaxX += tDeltaX } else { y += stepY; tMaxY += tDeltaY }
        cells.append((x, y))
        if g.isWall(x, y) { return (true, cells) }
    }
    return (false, cells)
}

func hasLineOfSight(_ g: WallGrid, from a: Vec2, to b: Vec2) -> Bool { !raycast(g, from: a, to: b).blocked }

struct VisionCone {
    var facing: Float          // radians
    var fov: Float             // full angle in radians
    var range: Float
    func contains(origin: Vec2, target: Vec2) -> Bool {
        let d = target - origin
        let dist = (d.x * d.x + d.y * d.y).squareRoot()
        if dist > range { return false }
        if dist < 1e-5 { return true }
        var diff = atan2(d.y, d.x) - facing
        while diff > .pi { diff -= 2 * .pi }
        while diff < -.pi { diff += 2 * .pi }
        return abs(diff) <= fov / 2 + 1e-6
    }
}

func canSee(_ g: WallGrid, origin: Vec2, cone: VisionCone, target: Vec2) -> Bool {
    cone.contains(origin: origin, target: target) && hasLineOfSight(g, from: origin, to: target)
}

/// All cells whose centre is visible from the origin (for debugging and for "fog of war" style reveals).
func visibleCells(_ g: WallGrid, origin: Vec2, cone: VisionCone) -> [Bool] {
    var out = [Bool](repeating: false, count: g.width * g.height)
    for y in 0..<g.height { for x in 0..<g.width {
        let c = Vec2(Float(x) + 0.5, Float(y) + 0.5)
        if g.isWall(x, y) {
            // a wall is "seen" if the ray reaches it (we draw its face)
            if cone.contains(origin: origin, target: c), !raycast(g, from: origin, to: c).cells.dropLast().contains(where: { g.isWall($0.0, $0.1) }) { out[y * g.width + x] = true }
        } else if canSee(g, origin: origin, cone: cone, target: c) { out[y * g.width + x] = true }
    } }
    return out
}

enum AwarenessState { case unaware, seeing, searching }

/// Remembers where the target was last seen and for how long to keep searching.
struct Perception {
    var memorySeconds: Float = 5
    private(set) var lastSeen: Vec2? = nil
    private(set) var sinceSeen: Float = .infinity
    private(set) var state: AwarenessState = .unaware
    mutating func update(dt: Float, sees: Bool, targetPos: Vec2) {
        if sees { lastSeen = targetPos; sinceSeen = 0; state = .seeing; return }
        sinceSeen += dt
        if lastSeen != nil && sinceSeen <= memorySeconds { state = .searching }
        else { lastSeen = nil; state = .unaware }
    }
}
