import Foundation

struct V2 {
    var x: Double, y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    static func + (a: V2, b: V2) -> V2 { V2(a.x + b.x, a.y + b.y) }
    static func * (a: V2, s: Double) -> V2 { V2(a.x * s, a.y * s) }
    var length: Double { (x * x + y * y).squareRoot() }
    var normalized: V2 { let l = length; return l > 0 ? V2(x / l, y / l) : V2(0, 0) }
}

struct KnockbackParams {
    var baseSpeed = 6.0            // launch speed at 0% damage, weight 1
    var growthPerPercent = 0.05    // extra launch speed per damage percent
    var drag = 3.0                 // 1/s: speed *= exp(-drag * dt). Distance travelled = launchSpeed / drag
    var stopSpeed = 0.5            // below this the victim is free again
    var wallRestitution = 0.7      // speed kept after a wall bounce
    var bounceMinSpeed = 4.0       // slower than this the victim just stops at the wall
    var maxBounces = 2
    var hitStop = 0.08             // seconds both fighters freeze on a hit
    var bounceHitStop = 0.05
}

enum BodyState { case free, hitStop, launched }

struct Body {
    var pos: V2
    var vel = V2(0, 0)
    var weight = 1.0
    var damage = 0.0                      // percent: more damage, farther flight
    private(set) var state = BodyState.free
    private(set) var hitStopLeft = 0.0
    private(set) var pendingVel = V2(0, 0)
    private(set) var bounces = 0

    init(pos: V2, weight: Double = 1, damage: Double = 0) { self.pos = pos; self.weight = weight; self.damage = damage }

    func launchSpeed(_ p: KnockbackParams) -> Double { (p.baseSpeed + p.growthPerPercent * damage) / weight }

    /// Freeze first, then fly: the velocity is stored and applied when the hit-stop ends.
    mutating func hit(direction: V2, params p: KnockbackParams) {
        pendingVel = direction.normalized * launchSpeed(p)
        vel = V2(0, 0)
        hitStopLeft = p.hitStop
        state = .hitStop
        bounces = 0
    }

    mutating func update(dt: Double, arenaMin: V2, arenaMax: V2, params p: KnockbackParams) {
        switch state {
        case .free: return
        case .hitStop:
            hitStopLeft -= dt
            if hitStopLeft <= 0 { vel = pendingVel; state = .launched }
            return
        case .launched: break
        }
        vel = vel * exp(-p.drag * dt)
        pos = pos + vel * dt

        // walls: reflect the normal component if fast enough, otherwise stop against the wall
        func bounceAxis(_ v: inout Double, _ pos: inout Double, lo: Double, hi: Double) -> Bool {
            var hitWall = false
            if pos < lo { pos = lo; hitWall = v < 0 } else if pos > hi { pos = hi; hitWall = v > 0 }
            guard hitWall else { return false }
            if abs(v) >= p.bounceMinSpeed && bounces < p.maxBounces { v = -v * p.wallRestitution; return true }
            v = 0
            return false
        }
        var bounced = false
        if bounceAxis(&vel.x, &pos.x, lo: arenaMin.x, hi: arenaMax.x) { bounced = true }
        if bounceAxis(&vel.y, &pos.y, lo: arenaMin.y, hi: arenaMax.y) { bounced = true }
        if bounced { bounces += 1; pendingVel = vel; vel = V2(0, 0); hitStopLeft = p.bounceHitStop; state = .hitStop }

        if state == .launched && vel.length < p.stopSpeed { vel = V2(0, 0); state = .free; bounces = 0 }
    }
}
