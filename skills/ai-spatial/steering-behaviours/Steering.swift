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

typealias Vec2 = SIMD2<Float>
@inline(__always) func length(_ v: Vec2) -> Float { (v.x * v.x + v.y * v.y).squareRoot() }
@inline(__always) func normalized(_ v: Vec2) -> Vec2 { let l = length(v); return l > 1e-6 ? v / l : .zero }
@inline(__always) func truncated(_ v: Vec2, _ m: Float) -> Vec2 { let l = length(v); return l > m ? v * (m / l) : v }
@inline(__always) func dot(_ a: Vec2, _ b: Vec2) -> Float { a.x * b.x + a.y * b.y }

struct Agent {
    var pos: Vec2
    var vel: Vec2 = .zero
    var maxSpeed: Float = 12          // units per second (starting guess)
    var maxForce: Float = 40          // units per second squared (starting guess)
    var radius: Float = 1
    var reaction: Float = 0.25        // seconds to correct velocity error: smaller is snappier (starting guess)
    var wanderAngle: Float = 0
    var heading: Vec2 { let n = normalized(vel); return n == .zero ? Vec2(1, 0) : n }
}

struct Circle { var c: Vec2; var r: Float }

/// Steering = how fast we want to change velocity to reach `desired`: (desired - velocity) / reaction.
/// Without the division the agent needs about one second to react, which makes arrive overshoot.
@inline(__always) func steer(_ a: Agent, desired: Vec2) -> Vec2 { (desired - a.vel) / a.reaction }

// MARK: single behaviours. Each returns an acceleration (not truncated yet).

func seek(_ a: Agent, _ target: Vec2) -> Vec2 {
    steer(a, desired: normalized(target - a.pos) * a.maxSpeed)
}

func flee(_ a: Agent, _ threat: Vec2, panicRadius: Float = .infinity) -> Vec2 {
    let d = a.pos - threat
    if length(d) > panicRadius { return .zero }
    return steer(a, desired: normalized(d) * a.maxSpeed)
}

/// Seek that slows down inside `slowRadius` and stops inside `stopRadius`.
func arrive(_ a: Agent, _ target: Vec2, slowRadius: Float = 10, stopRadius: Float = 0.2) -> Vec2 {
    let to = target - a.pos, dist = length(to)
    if dist < stopRadius { return steer(a, desired: .zero) }
    let speed = a.maxSpeed * min(1, dist / slowRadius)
    return steer(a, desired: normalized(to) * speed)
}

/// Reynolds wander: steer toward a point on a small circle projected ahead; nudge the angle randomly.
func wander<G: RandomNumberGenerator>(_ a: inout Agent, rng: inout G, circleDistance: Float = 4, circleRadius: Float = 2, jitter: Float = 0.5) -> Vec2 {
    a.wanderAngle += Float.random(in: -jitter...jitter, using: &rng)
    let h = a.heading
    let base = atan2(h.y, h.x) + a.wanderAngle
    let target = a.pos + h * circleDistance + Vec2(cos(base), sin(base)) * circleRadius
    return seek(a, target)
}

/// Push away from neighbours closer than `radius`, stronger when closer (1/d).
func separation(_ a: Agent, _ others: [Agent], radius: Float) -> Vec2 {
    var sum = Vec2.zero
    for o in others {
        let d = a.pos - o.pos, l = length(d)
        if l > 1e-5 && l < radius { sum += d / (l * l) }
    }
    if sum == .zero { return .zero }
    return steer(a, desired: normalized(sum) * a.maxSpeed)
}

func alignment(_ a: Agent, _ neighbours: [Agent]) -> Vec2 {
    guard !neighbours.isEmpty else { return .zero }
    var avg = Vec2.zero
    for n in neighbours { avg += n.vel }
    avg /= Float(neighbours.count)
    return steer(a, desired: normalized(avg) * a.maxSpeed)
}

func cohesion(_ a: Agent, _ neighbours: [Agent]) -> Vec2 {
    guard !neighbours.isEmpty else { return .zero }
    var c = Vec2.zero
    for n in neighbours { c += n.pos }
    return seek(a, c / Float(neighbours.count))
}

/// Look ahead along the velocity. If the segment passes through an obstacle (inflated by our radius),
/// push sideways, away from that obstacle's centre. The nearest threatening obstacle wins.
func obstacleAvoidance(_ a: Agent, _ obstacles: [Circle], lookAhead: Float = 14) -> Vec2 {
    let speedFactor = max(0.3, length(a.vel) / a.maxSpeed)
    let h = a.heading, reach = lookAhead * speedFactor
    var best: (t: Float, o: Circle)? = nil
    for o in obstacles {
        let rel = o.c - a.pos
        let t = max(0, min(reach, dot(rel, h)))                  // closest point on the segment
        let closest = a.pos + h * t
        if length(o.c - closest) < o.r + a.radius + 2.5, best == nil || t < best!.t { best = (t, o) }
    }
    guard let (t, o) = best else { return .zero }
    var side = (a.pos + h * t) - o.c
    side -= h * dot(side, h)                                     // keep only the sideways part
    if length(side) < 1e-3 { side = Vec2(-h.y, h.x) }            // dead centre: pick the left side
    let urgency = 1 - t / reach                                  // 0 far, 1 touching
    // lateral push, plus braking when the obstacle is close (buys time to turn)
    return normalized(side) * a.maxForce * (0.5 + 0.5 * urgency) - h * a.maxForce * 0.5 * urgency
}

// MARK: combining

/// Priority blending: forces are added in order until the force budget is used up.
/// Put the important ones (avoid obstacles, separation) first so they are never starved.
func accumulate(_ forces: [Vec2], maxForce: Float) -> Vec2 {
    var total = Vec2.zero
    for f in forces {
        let left = maxForce - length(total)
        if left <= 0 { break }
        total += truncated(f, left)
    }
    return total
}

/// Semi implicit Euler step with force and speed limits.
func integrate(_ a: inout Agent, force: Vec2, dt: Float) {
    a.vel += truncated(force, a.maxForce) * dt
    a.vel = truncated(a.vel, a.maxSpeed)
    a.pos += a.vel * dt
}

// MARK: flock

struct FlockParams {
    var neighbourRadius: Float = 10
    var separationRadius: Float = 3.5
    var wSeparation: Float = 1.8, wAlignment: Float = 1.0, wCohesion: Float = 0.9
    var wWander: Float = 0.3, wBoundary: Float = 1.2
    var worldSize: Float = 100
    var margin: Float = 12
}

func makeFlock(count: Int, seed: UInt64, size: Float = 100) -> [Agent] {
    var rng = SplitMix64(seed: seed)
    return (0..<count).map { _ in
        var a = Agent(pos: Vec2(Float.random(in: 20...(size - 20), using: &rng), Float.random(in: 20...(size - 20), using: &rng)))
        let ang = Float.random(in: 0..<(2 * .pi), using: &rng)
        a.vel = Vec2(cos(ang), sin(ang)) * Float.random(in: 4...10, using: &rng)
        a.wanderAngle = Float.random(in: -1...1, using: &rng)
        return a
    }
}

/// One simulation step for the whole flock. Naive neighbour search, O(n^2): fine up to a few hundred agents.
/// Use a spatial hash grid for more.
func stepFlock<G: RandomNumberGenerator>(_ agents: inout [Agent], obstacles: [Circle], params p: FlockParams, rng: inout G, dt: Float) {
    let snapshot = agents                       // everyone reads the same frame, no order bias
    for i in 0..<agents.count {
        var a = snapshot[i]
        var near: [Agent] = []
        for j in 0..<snapshot.count where j != i {
            if length(snapshot[j].pos - a.pos) < p.neighbourRadius { near.append(snapshot[j]) }
        }
        // soft walls: inside the margin, ask for a velocity pointing back in (no target point needed)
        var want = Vec2.zero
        if a.pos.x < p.margin { want.x = a.maxSpeed } else if a.pos.x > p.worldSize - p.margin { want.x = -a.maxSpeed }
        if a.pos.y < p.margin { want.y = a.maxSpeed } else if a.pos.y > p.worldSize - p.margin { want.y = -a.maxSpeed }
        let boundary = want == .zero ? Vec2.zero : steer(a, desired: want)
        let avoid = obstacleAvoidance(a, obstacles)
        let sep = separation(a, near, radius: p.separationRadius) * p.wSeparation
        let ali = alignment(a, near) * p.wAlignment
        let coh = cohesion(a, near) * p.wCohesion
        let wan = wander(&a, rng: &rng) * p.wWander
        // tier 1: must-haves in priority order. tier 2: the flocking mix as a plain weighted sum.
        let flockMix = truncated(sep, a.maxForce) + truncated(ali, a.maxForce) + truncated(coh, a.maxForce) + wan
        let force = accumulate([avoid, boundary * p.wBoundary, flockMix], maxForce: a.maxForce)
        integrate(&a, force: force, dt: dt)
        resolveCollisions(&a, obstacles)
        agents[i] = a
    }
}

/// Safety net: steering makes agents go around obstacles, this guarantees they never end up inside one.
/// Push the agent out to the surface and cancel the velocity component that points into the obstacle.
func resolveCollisions(_ a: inout Agent, _ obstacles: [Circle]) {
    for o in obstacles {
        let d = a.pos - o.c, l = length(d), minDist = o.r + a.radius * 0.5
        if l < minDist {
            let n = l > 1e-6 ? d / l : Vec2(1, 0)
            a.pos = o.c + n * minDist
            let vn = dot(a.vel, n)
            if vn < 0 { a.vel -= n * vn }
        }
    }
}

func minPairDistance(_ a: [Agent]) -> Float {
    var m = Float.infinity
    for i in 0..<a.count { for j in (i + 1)..<a.count { m = min(m, length(a[i].pos - a[j].pos)) } }
    return m
}
func velocityCoherence(_ a: [Agent]) -> Float {       // 1 = all heading the same way
    var s = Vec2.zero
    for x in a { s += normalized(x.vel) }
    return length(s) / Float(a.count)
}
func spread(_ a: [Agent]) -> Float {                   // mean distance from centroid
    var c = Vec2.zero
    for x in a { c += x.pos }
    c /= Float(a.count)
    return a.reduce(0) { $0 + length($1.pos - c) } / Float(a.count)
}

/// Average over agents of how well each agrees with the headings of its neighbours (1 = perfectly, ~0 = random).
func localCoherence(_ a: [Agent], radius: Float = 10) -> Float {
    var total: Float = 0, n = 0
    for i in 0..<a.count {
        var s = Vec2.zero
        for j in 0..<a.count where j != i && length(a[j].pos - a[i].pos) < radius { s += normalized(a[j].vel) }
        if s != .zero { total += dot(normalized(a[i].vel), normalized(s)); n += 1 }
    }
    return n > 0 ? total / Float(n) : 0
}
