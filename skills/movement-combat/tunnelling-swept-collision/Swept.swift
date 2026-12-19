import Foundation

struct Vec2 {
    var x: Double, y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    func dot(_ o: Vec2) -> Double { x * o.x + y * o.y }
    var length: Double { dot(self).squareRoot() }
    var normalized: Vec2 { let l = length; return l > 0 ? Vec2(x / l, y / l) : Vec2(0, 0) }
}

/// Axis aligned box by its centre and half extents.
struct Box {
    var center: Vec2
    var half: Vec2
    var min: Vec2 { center - half }
    var max: Vec2 { center + half }
    /// What a discrete (once per frame) collision check sees. Touching edges do not count.
    func overlaps(_ o: Box) -> Bool {
        min.x < o.max.x && max.x > o.min.x && min.y < o.max.y && max.y > o.min.y
    }
}

/// `t` is the fraction (0...1) of the frame's movement completed at first contact. `normal` points away from the surface.
struct SweepHit { var t: Double; var normal: Vec2 }

/// Swept AABB against a static box. Minkowski trick: grow the wall by the mover's half size, then the mover is a point
/// travelling along `delta`, and we need the entry time of a ray against a box (slab method).
func sweepBox(_ mover: Box, delta: Vec2, against wall: Box) -> SweepHit? {
    if mover.overlaps(wall) { return SweepHit(t: 0, normal: Vec2(0, 0)) }
    let lo = wall.min - mover.half, hi = wall.max + mover.half
    let o = mover.center
    var tEnter = -Double.infinity, tExit = Double.infinity
    var normal = Vec2(0, 0)

    func axis(_ o: Double, _ d: Double, _ lo: Double, _ hi: Double, _ n: Vec2) -> Bool {
        if d == 0 { return o > lo && o < hi }          // parallel: must already be inside the slab
        var t1 = (lo - o) / d, t2 = (hi - o) / d
        if t1 > t2 { swap(&t1, &t2) }
        if t1 > tEnter { tEnter = t1; normal = n * (d > 0 ? -1 : 1) }
        tExit = Swift.min(tExit, t2)
        return true
    }
    guard axis(o.x, delta.x, lo.x, hi.x, Vec2(1, 0)), axis(o.y, delta.y, lo.y, hi.y, Vec2(0, 1)) else { return nil }
    if tEnter > tExit || tExit < 0 || tEnter > 1 || tEnter < 0 { return nil }
    return SweepHit(t: tEnter, normal: normal)
}

/// Smallest t in 0...1 where origin + t*delta is at distance `r` from `c` (entering), or nil.
func rayVsCircle(origin: Vec2, delta: Vec2, center c: Vec2, radius r: Double) -> Double? {
    let m = origin - c
    let a = delta.dot(delta), b = 2 * m.dot(delta), cc = m.dot(m) - r * r
    if cc <= 0 { return 0 }                      // already inside
    if a == 0 { return nil }
    let disc = b * b - 4 * a * cc
    if disc < 0 { return nil }
    let t = (-b - disc.squareRoot()) / (2 * a)
    return (t >= 0 && t <= 1) ? t : nil
}

/// Ray against the segment a-b. Returns t along the ray in 0...1.
func rayVsSegment(origin: Vec2, delta: Vec2, a: Vec2, b: Vec2) -> Double? {
    let e = b - a
    let denom = delta.x * e.y - delta.y * e.x      // cross(delta, e)
    if abs(denom) < 1e-12 { return nil }           // parallel
    let w = a - origin
    let t = (w.x * e.y - w.y * e.x) / denom
    let u = (w.x * delta.y - w.y * delta.x) / denom
    return (t >= 0 && t <= 1 && u >= 0 && u <= 1) ? t : nil
}

func distance(from p: Vec2, toSegment a: Vec2, _ b: Vec2) -> (d: Double, closest: Vec2) {
    let e = b - a
    let t = max(0, min(1, (p - a).dot(e) / e.dot(e)))
    let c = a + e * t
    return ((p - c).length, c)
}

/// A circle moving by `delta` against a segment: a swept "capsule" test made of
/// two offset lines (the flat sides) and two circles (the end caps).
func sweepCircle(center: Vec2, radius r: Double, delta: Vec2, segment a: Vec2, _ b: Vec2) -> SweepHit? {
    let start = distance(from: center, toSegment: a, b)
    if start.d < r { return SweepHit(t: 0, normal: (center - start.closest).normalized) }

    var best: SweepHit? = nil
    func offer(_ t: Double, _ n: Vec2) { if best == nil || t < best!.t { best = SweepHit(t: t, normal: n) } }

    let side = (b - a).normalized
    let n = Vec2(-side.y, side.x)
    for s in [-1.0, 1.0] {
        let off = n * (s * r)
        if let t = rayVsSegment(origin: center, delta: delta, a: a + off, b: b + off) { offer(t, n * s) }
    }
    for end in [a, b] {
        if let t = rayVsCircle(origin: center, delta: delta, center: end, radius: r) {
            offer(t, (center + delta * t - end).normalized)
        }
    }
    return best
}

/// Remove the part of a velocity that points into a surface (slide along it).
func slide(_ v: Vec2, normal n: Vec2) -> Vec2 {
    let d = v.dot(n)
    return d < 0 ? v - n * d : v
}

/// How many substeps keep each step below half the thinnest obstacle. A cheap alternative to sweeping.
func substeps(speed: Double, dt: Double, thinnestObstacle: Double) -> Int {
    max(1, Int((speed * dt / (0.5 * thinnestObstacle)).rounded(.up)))
}
