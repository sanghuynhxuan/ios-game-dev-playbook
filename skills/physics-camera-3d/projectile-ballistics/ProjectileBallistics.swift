import Foundation
import simd

/// Analytic ballistic launch solution for a fixed speed and constant gravity.
public struct BallisticSolution {
    public var launchVelocity: SIMD3<Float>
    public var launchAngleRad: Float
    public var flightTime: Float
    public var apexHeight: Float
}

/// Both valid vacuum arcs (low direct trajectory and high lofted trajectory).
public struct BallisticArcPair {
    public var lowArc: BallisticSolution
    public var highArc: BallisticSolution
}

/// Solves for both low and high ballistic launch arcs from origin to target under constant gravity.
/// Returns nil if the target is outside maximum range (negative discriminant).
public func solveBallisticArcs(
    origin: SIMD3<Float>,
    target: SIMD3<Float>,
    speed: Float,
    gravity: Float = 9.81
) -> BallisticArcPair? {
    guard speed > 1e-4, gravity > 1e-5 else { return nil }
    let delta = target - origin
    let horiz = SIMD3<Float>(delta.x, 0, delta.z)
    let d = simd_length(horiz)
    let dy = delta.y
    let v2 = speed * speed
    let v4 = v2 * v2

    // Purely vertical shot edge case
    if d < 1e-5 {
        let discVert = v2 - 2.0 * gravity * dy
        guard discVert >= 0 else { return nil }
        let s = sqrt(discVert)
        let tLow = (speed - s) / gravity
        let tHigh = (speed + s) / gravity
        guard tHigh > 0 else { return nil }
        let vel = SIMD3<Float>(0, speed, 0)
        let apex = origin.y + v2 / (2.0 * gravity)
        let low = BallisticSolution(launchVelocity: vel, launchAngleRad: Float.pi * 0.5, flightTime: max(tLow, 0), apexHeight: apex)
        let high = BallisticSolution(launchVelocity: vel, launchAngleRad: Float.pi * 0.5, flightTime: tHigh, apexHeight: apex)
        return BallisticArcPair(lowArc: low, highArc: high)
    }

    let disc = v4 - gravity * (gravity * d * d + 2.0 * dy * v2)
    if disc < 0 {
        return nil
    }

    let root = sqrt(disc)
    let denom = gravity * d
    let tanLow = (v2 - root) / denom
    let tanHigh = (v2 + root) / denom

    let horizDir = horiz / d

    func makeSolution(tanTheta: Float) -> BallisticSolution {
        let theta = atan(tanTheta)
        let cosT = cos(theta)
        let sinT = sin(theta)
        let vx = speed * cosT
        let vy = speed * sinT
        let vel = horizDir * vx + SIMD3<Float>(0, vy, 0)
        let t = d / max(vx, 1e-6)
        let apexY = vy > 0 ? (origin.y + (vy * vy) / (2.0 * gravity)) : origin.y
        return BallisticSolution(launchVelocity: vel, launchAngleRad: theta, flightTime: t, apexHeight: apexY)
    }

    let low = makeSolution(tanTheta: tanLow)
    let high = makeSolution(tanTheta: tanHigh)
    return BallisticArcPair(lowArc: low, highArc: high)
}

/// Evaluates exact analytic vacuum position at time t.
public func evalVacuumPosition(
    origin: SIMD3<Float>,
    velocity: SIMD3<Float>,
    gravity: Float,
    time t: Float
) -> SIMD3<Float> {
    origin + velocity * t + SIMD3<Float>(0, -0.5 * gravity * t * t, 0)
}

public struct InterceptSolution {
    public var launchVelocity: SIMD3<Float>
    public var interceptPoint: SIMD3<Float>
    public var interceptTime: Float
    public var iterations: Int
}

/// Exact quadratic straight-line (zero-gravity) lead intercept solver.
public func solveLinearLeadIntercept(
    shooterPos: SIMD3<Float>,
    targetPos: SIMD3<Float>,
    targetVel: SIMD3<Float>,
    projectileSpeed: Float
) -> InterceptSolution? {
    guard projectileSpeed > 1e-4 else { return nil }
    let r = targetPos - shooterPos
    let a = simd_dot(targetVel, targetVel) - projectileSpeed * projectileSpeed
    let b = 2.0 * simd_dot(r, targetVel)
    let c = simd_dot(r, r)

    let t: Float
    if abs(a) < 1e-6 {
        guard abs(b) > 1e-6 else { return nil }
        t = -c / b
        guard t > 0 else { return nil }
    } else {
        let disc = b * b - 4.0 * a * c
        guard disc >= 0 else { return nil }
        let sqrtD = sqrt(disc)
        let t1 = (-b - sqrtD) / (2.0 * a)
        let t2 = (-b + sqrtD) / (2.0 * a)
        let candidates = [t1, t2].filter { $0 > 1e-5 }
        guard let best = candidates.min() else { return nil }
        t = best
    }

    let impact = targetPos + targetVel * t
    let vel = (impact - shooterPos) / t
    return InterceptSolution(launchVelocity: vel, interceptPoint: impact, interceptTime: t, iterations: 1)
}

/// Iterative ballistic lead solver predicting impact point and time for a constant-velocity target under gravity.
public func solveBallisticLeadIntercept(
    shooterPos: SIMD3<Float>,
    targetPos: SIMD3<Float>,
    targetVel: SIMD3<Float>,
    speed: Float,
    gravity: Float = 9.81,
    preferHighArc: Bool = false,
    maxIterations: Int = 32
) -> InterceptSolution? {
    guard speed > 1e-4, gravity > 1e-5 else { return nil }

    var tEst: Float
    if let lin = solveLinearLeadIntercept(
        shooterPos: shooterPos,
        targetPos: targetPos,
        targetVel: targetVel,
        projectileSpeed: speed
    ) {
        tEst = lin.interceptTime
    } else {
        tEst = simd_length(targetPos - shooterPos) / speed
    }

    var lastSolution: BallisticSolution? = nil
    var usedIters = 0

    for iter in 1...maxIterations {
        usedIters = iter
        let predicted = targetPos + targetVel * tEst
        guard let pair = solveBallisticArcs(origin: shooterPos, target: predicted, speed: speed, gravity: gravity) else {
            return nil
        }
        let chosen = preferHighArc ? pair.highArc : pair.lowArc
        lastSolution = chosen
        let dtErr = chosen.flightTime - tEst
        if abs(dtErr) < 1e-5 {
            tEst = chosen.flightTime
            break
        }
        // Damped fixed-point update prevents oscillation for high arcs or fast receding targets.
        let alpha: Float = preferHighArc ? 0.45 : 0.7
        tEst = max(1e-4, tEst + alpha * dtErr)
    }

    guard let sol = lastSolution else { return nil }
    let impact = targetPos + targetVel * sol.flightTime
    let landed = evalVacuumPosition(origin: shooterPos, velocity: sol.launchVelocity, gravity: gravity, time: sol.flightTime)
    if simd_length(landed - impact) > 0.05 {
        return nil
    }
    return InterceptSolution(
        launchVelocity: sol.launchVelocity,
        interceptPoint: impact,
        interceptTime: sol.flightTime,
        iterations: usedIters
    )
}

public struct DragProjectileConfig {
    public var gravity: Float
    /// Quadratic drag constant k = 0.5 * rho * Cd * A / m (units: 1/m).
    public var dragCoeff: Float

    public init(gravity: Float = 9.81, dragCoeff: Float = 0.015) {
        self.gravity = gravity
        self.dragCoeff = dragCoeff
    }
}

public struct ProjectileSample {
    public var position: SIMD3<Float>
    public var velocity: SIMD3<Float>
    public var time: Float
}

/// Semi-implicit Euler projectile simulation with quadratic air drag (a_drag = -k * |v| * v).
public func simulateProjectile(
    origin: SIMD3<Float>,
    launchVelocity: SIMD3<Float>,
    config: DragProjectileConfig,
    dt: Float = 1.0 / 240.0,
    maxTime: Float = 12.0,
    stopAtY: Float? = 0.0
) -> [ProjectileSample] {
    var pos = origin
    var vel = launchVelocity
    var t: Float = 0.0
    var samples: [ProjectileSample] = [ProjectileSample(position: pos, velocity: vel, time: t)]

    let maxSteps = Int(ceil(maxTime / dt))
    for _ in 0..<maxSteps {
        let speed = simd_length(vel)
        let dragAccel = -config.dragCoeff * speed * vel
        let accel = SIMD3<Float>(0, -config.gravity, 0) + dragAccel

        let prevPos = pos
        let prevT = t

        // Semi-implicit Euler: update velocity first, then advance position.
        vel += accel * dt
        pos += vel * dt
        t += dt

        if let floorY = stopAtY, t > dt * 2.0, pos.y <= floorY, prevPos.y > floorY {
            let frac = (prevPos.y - floorY) / max(prevPos.y - pos.y, 1e-6)
            let hitPos = prevPos + (pos - prevPos) * frac
            let hitT = prevT + dt * frac
            samples.append(ProjectileSample(position: hitPos, velocity: vel, time: hitT))
            break
        }
        samples.append(ProjectileSample(position: pos, velocity: vel, time: t))
    }
    return samples
}

public struct SplitMix64 {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    public mutating func nextFloat(in range: ClosedRange<Float>) -> Float {
        let u = Float(nextUInt64() >> 40) / Float(1 << 24)
        return range.lowerBound + u * (range.upperBound - range.lowerBound)
    }
}
