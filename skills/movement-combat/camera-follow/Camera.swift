import Foundation

struct Vec2 {
    var x: Double, y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
}

struct CameraConfig {
    var viewHalf = Vec2(8, 4.5)               // half of the visible world rectangle
    var deadZoneHalf = Vec2(1.0, 0.7)         // target can wander this far from the centre before the camera moves
    var followRate = 6.0                      // 1/s: higher = snappier (time constant = 1/rate)
    var lookAheadDistance = 2.5               // world units shown ahead of a running target
    var lookAheadSpeedRef = 6.0               // target speed that gives full look-ahead
    var lookAheadRate = 3.0                   // 1/s: how fast the look-ahead itself eases
    var boundsMin = Vec2(0, 0)                // level rectangle
    var boundsMax = Vec2(80, 14)
    var maxShakeOffset = 0.8                  // world units at trauma 1
    var traumaDecay = 1.2                     // trauma lost per second
    var shakeFrequency = 16.0                 // noise samples per second
}

/// Deterministic smooth noise in -1...1 (value noise with smoothstep), a pure function of (x, seed).
func smoothNoise(_ x: Double, seed: UInt32) -> Double {
    func h(_ n: Int) -> Double {
        var v = UInt32(truncatingIfNeeded: n) &* 374761393 &+ seed &* 668265263
        v = (v ^ (v >> 13)) &* 1274126177
        v ^= v >> 16
        return Double(v) / Double(UInt32.max) * 2 - 1
    }
    let i = Int(floor(x)), f = x - floor(x)
    let s = f * f * (3 - 2 * f)
    return h(i) * (1 - s) + h(i + 1) * s
}

struct Camera2D {
    var center: Vec2
    private(set) var lookAhead = 0.0
    private(set) var trauma = 0.0
    private(set) var time = 0.0

    init(center: Vec2) { self.center = center }

    mutating func addTrauma(_ amount: Double) { trauma = min(1, trauma + amount) }

    mutating func update(dt: Double, target: Vec2, targetVelocity: Vec2, cfg: CameraConfig) {
        // 1. look-ahead eases toward (velocity / ref) * distance
        let want = max(-1, min(1, targetVelocity.x / cfg.lookAheadSpeedRef)) * cfg.lookAheadDistance
        lookAhead += (want - lookAhead) * (1 - exp(-cfg.lookAheadRate * dt))

        // 2. dead zone: the camera only chases when the focus point leaves the box around the centre
        let focus = Vec2(target.x + lookAhead, target.y)
        var goal = center
        if focus.x > center.x + cfg.deadZoneHalf.x { goal.x = focus.x - cfg.deadZoneHalf.x }
        else if focus.x < center.x - cfg.deadZoneHalf.x { goal.x = focus.x + cfg.deadZoneHalf.x }
        if focus.y > center.y + cfg.deadZoneHalf.y { goal.y = focus.y - cfg.deadZoneHalf.y }
        else if focus.y < center.y - cfg.deadZoneHalf.y { goal.y = focus.y + cfg.deadZoneHalf.y }

        // 3. exponential smoothing: frame-rate independent
        let k = 1 - exp(-cfg.followRate * dt)
        center = center + Vec2((goal.x - center.x) * k, (goal.y - center.y) * k)

        // 4. keep the view inside the level
        center = clamped(center, cfg)

        // 5. trauma decays linearly, noise clock advances
        trauma = max(0, trauma - cfg.traumaDecay * dt)
        time += dt
    }

    func clamped(_ c: Vec2, _ cfg: CameraConfig) -> Vec2 {
        func axis(_ v: Double, _ lo: Double, _ hi: Double, _ half: Double) -> Double {
            if hi - lo <= 2 * half { return (lo + hi) / 2 }     // level smaller than the view: centre it
            return min(max(v, lo + half), hi - half)
        }
        return Vec2(axis(c.x, cfg.boundsMin.x, cfg.boundsMax.x, cfg.viewHalf.x),
                    axis(c.y, cfg.boundsMin.y, cfg.boundsMax.y, cfg.viewHalf.y))
    }

    /// Trauma-based shake: strength = trauma^2, direction from smooth noise.
    func shakeOffset(_ cfg: CameraConfig) -> Vec2 {
        let s = trauma * trauma * cfg.maxShakeOffset
        return Vec2(s * smoothNoise(time * cfg.shakeFrequency, seed: 1), s * smoothNoise(time * cfg.shakeFrequency, seed: 2))
    }

    /// What the renderer should use: the smoothed centre plus shake, still inside the level.
    func renderCenter(_ cfg: CameraConfig) -> Vec2 { clamped(center + shakeOffset(cfg), cfg) }
}
