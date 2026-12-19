import Foundation

typealias Vec2 = SIMD2<Float>
@inline(__always) func len(_ v: Vec2) -> Float { (v.x * v.x + v.y * v.y).squareRoot() }
@inline(__always) func norm(_ v: Vec2) -> Vec2 { let l = len(v); return l > 1e-6 ? v / l : .zero }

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

enum Shape { case line, column, wedge, circle, block(columns: Int) }

/// Slot offsets in the formation's local frame: +x is forward, +y is to the left. Centred on the leader position.
func slotOffsets(_ shape: Shape, count n: Int, spacing s: Float) -> [Vec2] {
    guard n > 0 else { return [] }
    switch shape {
    case .line:    return (0..<n).map { Vec2(0, (Float($0) - Float(n - 1) / 2) * s) }
    case .column:  return (0..<n).map { Vec2(-(Float($0) - Float(n - 1) / 2) * s, 0) }
    case .wedge:   // tip at the front, rows widen backwards: 1, 2, 3, ...
        var out: [Vec2] = []; var row = 0
        while out.count < n { for k in 0...row where out.count < n { out.append(Vec2(-Float(row) * s * 0.9, (Float(k) - Float(row) / 2) * s)) }; row += 1 }
        return out
    case .circle:
        if n == 1 { return [.zero] }
        let r = max(s, s * Float(n) / (2 * .pi))
        return (0..<n).map { let a = 2 * Float.pi * Float($0) / Float(n); return Vec2(cos(a) * r, sin(a) * r) }
    case .block(let cols):
        let rows = (n + cols - 1) / cols
        return (0..<n).map { i in
            let r = i / cols, c = i % cols, inRow = min(cols, n - r * cols)
            return Vec2(-(Float(r) - Float(rows - 1) / 2) * s, (Float(c) - Float(inRow - 1) / 2) * s)
        }
    }
}

func rotate(_ v: Vec2, by a: Float) -> Vec2 { Vec2(v.x * cos(a) - v.y * sin(a), v.x * sin(a) + v.y * cos(a)) }

/// Optimal assignment (Hungarian algorithm, O(n^3)): units[i] to slots[j] minimising the total walking distance.
/// Returns slotOfUnit. Minimising the sum of plain distances also guarantees no two paths cross
/// (uncrossing two paths always shortens the total, by the triangle inequality).
func assignOptimal(units: [Vec2], slots: [Vec2]) -> [Int] {
    let n = units.count; precondition(slots.count == n)
    if n == 0 { return [] }
    var a = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: n + 1)
    for i in 0..<n { for j in 0..<n { a[i + 1][j + 1] = Double(len(units[i] - slots[j])) } }
    var u = [Double](repeating: 0, count: n + 1), v = [Double](repeating: 0, count: n + 1)
    var p = [Int](repeating: 0, count: n + 1), way = [Int](repeating: 0, count: n + 1)
    for i in 1...n {
        p[0] = i; var j0 = 0
        var minv = [Double](repeating: .infinity, count: n + 1), used = [Bool](repeating: false, count: n + 1)
        repeat {
            used[j0] = true; let i0 = p[j0]; var delta = Double.infinity, j1 = 0
            for j in 1...n where !used[j] {
                let cur = a[i0][j] - u[i0] - v[j]
                if cur < minv[j] { minv[j] = cur; way[j] = j0 }
                if minv[j] < delta { delta = minv[j]; j1 = j }
            }
            for j in 0...n { if used[j] { u[p[j]] += delta; v[j] -= delta } else { minv[j] -= delta } }
            j0 = j1
        } while p[j0] != 0
        repeat { let j1 = way[j0]; p[j0] = p[j1]; j0 = j1 } while j0 != 0
    }
    var result = [Int](repeating: 0, count: n)
    for j in 1...n { result[p[j] - 1] = j - 1 }
    return result
}

/// Cheap alternative: each unit grabs the nearest free slot in order. Not optimal, can cross paths.
func assignGreedy(units: [Vec2], slots: [Vec2]) -> [Int] {
    var free = Array(0..<slots.count); var out = [Int](repeating: 0, count: units.count)
    for (i, u) in units.enumerated() {
        var bi = 0
        for k in 1..<free.count where len(u - slots[free[k]]) < len(u - slots[free[bi]]) { bi = k }
        out[i] = free[bi]; free.remove(at: bi)
    }
    return out
}
func totalCost(_ units: [Vec2], _ slots: [Vec2], _ assign: [Int]) -> Float {
    var c: Float = 0; for (i, j) in assign.enumerated() { c += len(units[i] - slots[j]) }; return c
}

struct Soldier { var pos: Vec2; var vel: Vec2 = .zero; var slot = 0; var alive = true }

/// A leader walks a path; soldiers walk to their slot with arrive steering.
/// The leader slows down when the slowest soldier lags (keeps the formation together).
struct Formation {
    var shape: Shape
    var spacing: Float = 2
    var leaderPos: Vec2
    var heading: Float = 0                 // radians, smoothed
    var leaderSpeed: Float = 6
    var soldierSpeed: Float = 8
    var turnRate: Float = 2                // radians per second, limits how fast the whole formation rotates
    var soldiers: [Soldier]
    var reassignEvery = 30                 // ticks
    private var tick = 0

    init(shape: Shape, leader: Vec2, soldiers positions: [Vec2], spacing: Float = 2) {
        self.shape = shape; self.spacing = spacing; leaderPos = leader
        soldiers = positions.map { Soldier(pos: $0) }
        reassign()
    }

    var alive: [Int] { soldiers.indices.filter { soldiers[$0].alive } }
    func slotWorld(_ k: Int, count: Int) -> Vec2 { leaderPos + rotate(slotOffsets(shape, count: count, spacing: spacing)[k], by: heading) }

    mutating func reassign() {
        let ids = alive; guard !ids.isEmpty else { return }
        let slots = slotOffsets(shape, count: ids.count, spacing: spacing).map { leaderPos + rotate($0, by: heading) }
        let a = assignOptimal(units: ids.map { soldiers[$0].pos }, slots: slots)
        for (k, id) in ids.enumerated() { soldiers[id].slot = a[k] }
    }

    func maxLag() -> Float {
        let ids = alive; let slots = slotOffsets(shape, count: ids.count, spacing: spacing)
        return ids.map { len(soldiers[$0].pos - (leaderPos + rotate(slots[soldiers[$0].slot], by: heading))) }.max() ?? 0
    }

    mutating func step(towards target: Vec2, dt: Float) {
        tick += 1
        let to = target - leaderPos, dist = len(to)
        if dist > 0.05 {
            let want = atan2(to.y, to.x)
            var diff = want - heading; while diff > .pi { diff -= 2 * .pi }; while diff < -.pi { diff += 2 * .pi }
            heading += max(-turnRate * dt, min(turnRate * dt, diff))
            let lag = maxLag()
            let slow = max(0.1, 1 - lag / (spacing * 4))              // lag of 4 spacings: leader crawls
            leaderPos += norm(to) * min(dist, leaderSpeed * slow * dt)
        }
        if tick % reassignEvery == 0 { reassign() }
        let ids = alive; let slots = slotOffsets(shape, count: ids.count, spacing: spacing)
        for id in ids {
            let goal = leaderPos + rotate(slots[soldiers[id].slot], by: heading)
            let d = goal - soldiers[id].pos, dd = len(d)
            let speed = soldierSpeed * min(1, dd / 3)
            let desired = norm(d) * speed
            soldiers[id].vel += (desired - soldiers[id].vel) * min(1, 8 * dt)
            soldiers[id].pos += soldiers[id].vel * dt
        }
    }
    mutating func kill(_ id: Int) { soldiers[id].alive = false; reassign() }
}
