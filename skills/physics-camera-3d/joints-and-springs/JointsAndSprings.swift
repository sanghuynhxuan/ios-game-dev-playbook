import Foundation

public struct Vec2: Equatable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Vec2(0, 0)
    public var lengthSq: Double { x * x + y * y }
    public var length: Double { sqrt(lengthSq) }

    public func normalized() -> Vec2 {
        let len = length
        return len > 1e-12 ? Vec2(x / len, y / len) : .zero
    }

    public func rotated(by radians: Double) -> Vec2 {
        let c = cos(radians)
        let s = sin(radians)
        return Vec2(x * c - y * s, x * s + y * c)
    }

    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (v: Vec2, s: Double) -> Vec2 { Vec2(v.x * s, v.y * s) }
    public static func += (a: inout Vec2, b: Vec2) { a = a + b }
    public static func -= (a: inout Vec2, b: Vec2) { a = a - b }
}

public func dot(_ a: Vec2, _ b: Vec2) -> Double { a.x * b.x + a.y * b.y }
public func cross(_ a: Vec2, _ b: Vec2) -> Double { a.x * b.y - a.y * b.x }

/// Signed angle from vector a to vector b in [-pi, pi].
public func signedAngle(from a: Vec2, to b: Vec2) -> Double {
    atan2(cross(a, b), dot(a, b))
}

public struct SpringParams {
    public let mass: Double
    public let stiffness: Double
    public let damping: Double

    public init(mass: Double = 1.0, stiffness: Double, damping: Double) {
        self.mass = mass
        self.stiffness = stiffness
        self.damping = damping
    }

    /// Construct Hooke stiffness k and viscous damping c from natural angular frequency omega0 (rad/s)
    /// and dimensionless damping ratio zeta (zeta < 1 underdamped, = 1 critical, > 1 overdamped).
    public static func fromFrequency(omega0: Double, zeta: Double, mass: Double = 1.0) -> SpringParams {
        let k = mass * omega0 * omega0
        let c = 2.0 * zeta * sqrt(k * mass)
        return SpringParams(mass: mass, stiffness: k, damping: c)
    }

    public var omega0: Double { sqrt(stiffness / mass) }
    public var zeta: Double { damping / (2.0 * sqrt(stiffness * mass)) }
}

public struct SpringDamper1D {
    public var position: Double
    public var velocity: Double
    public var target: Double
    public let params: SpringParams

    public init(position: Double, velocity: Double = 0.0, target: Double = 0.0, params: SpringParams) {
        self.position = position
        self.velocity = velocity
        self.target = target
        self.params = params
    }

    /// Semi-implicit Euler integration with optional substepping for stiff springs.
    public mutating func step(dt: Double, substeps: Int = 1) {
        let n = max(1, substeps)
        let h = dt / Double(n)
        for _ in 0..<n {
            let displacement = position - target
            let force = -params.stiffness * displacement - params.damping * velocity
            let accel = force / params.mass
            velocity += accel * h
            position += velocity * h
        }
    }

    /// Exact closed-form displacement x(t) for a damped harmonic oscillator relative to target = 0.
    public static func analyticalDisplacement(
        t: Double,
        x0: Double,
        v0: Double,
        omega0: Double,
        zeta: Double
    ) -> Double {
        if t <= 0 { return x0 }
        let eps = 1e-7
        if zeta < 1.0 - eps {
            // Underdamped: decaying oscillation.
            let wd = omega0 * sqrt(1.0 - zeta * zeta)
            let env = exp(-zeta * omega0 * t)
            let a = x0
            let b = (v0 + zeta * omega0 * x0) / wd
            return env * (a * cos(wd * t) + b * sin(wd * t))
        } else if abs(zeta - 1.0) <= eps {
            // Critically damped: fastest non-oscillatory decay.
            return exp(-omega0 * t) * (x0 + (v0 + omega0 * x0) * t)
        } else {
            // Overdamped: sum of two real exponentials.
            let disc = omega0 * sqrt(zeta * zeta - 1.0)
            let r1 = -zeta * omega0 + disc
            let r2 = -zeta * omega0 - disc
            let c1 = (v0 - r2 * x0) / (r1 - r2)
            let c2 = x0 - c1
            return c1 * exp(r1 * t) + c2 * exp(r2 * t)
        }
    }
}

public struct Particle2D {
    public var position: Vec2
    public var prevPosition: Vec2
    public var velocity: Vec2
    public let invMass: Double

    public init(position: Vec2, invMass: Double) {
        self.position = position
        self.prevPosition = position
        self.velocity = .zero
        self.invMass = invMass
    }

    public var isPinned: Bool { invMass == 0 }
}

public struct DistanceConstraint {
    public let indexA: Int
    public let indexB: Int
    public let restLength: Double
    /// XPBD compliance alpha (0 = infinitely stiff PBD; > 0 = elastic stretch).
    public let compliance: Double
    public var lambda: Double = 0.0

    public init(indexA: Int, indexB: Int, restLength: Double, compliance: Double = 0.0) {
        self.indexA = indexA
        self.indexB = indexB
        self.restLength = restLength
        self.compliance = max(0.0, compliance)
    }
}

public struct AngleLimitConstraint {
    public let prevIndex: Int
    public let pivotIndex: Int
    public let nextIndex: Int
    public let minAngle: Double
    public let maxAngle: Double

    public init(prevIndex: Int, pivotIndex: Int, nextIndex: Int, minAngle: Double, maxAngle: Double) {
        self.prevIndex = prevIndex
        self.pivotIndex = pivotIndex
        self.nextIndex = nextIndex
        self.minAngle = minAngle
        self.maxAngle = maxAngle
    }
}

public struct ChainWorld2D {
    public var particles: [Particle2D] = []
    public var distanceConstraints: [DistanceConstraint] = []
    public var angleConstraints: [AngleLimitConstraint] = []
    public var gravity: Vec2 = Vec2(0, -9.81)
    public var linearDrag: Double = 0.15

    public init() {}

    public mutating func step(dt: Double, iterations: Int = 8, substeps: Int = 4) {
        let sub = max(1, substeps)
        let iters = max(1, iterations)
        let h = dt / Double(sub)
        let dragFactor = max(0.0, 1.0 - linearDrag * h)

        for _ in 0..<sub {
            // 1. Predict unconstrained positions.
            for i in particles.indices {
                if particles[i].isPinned {
                    particles[i].velocity = .zero
                    particles[i].prevPosition = particles[i].position
                    continue
                }
                particles[i].prevPosition = particles[i].position
                particles[i].velocity = (particles[i].velocity + gravity * h) * dragFactor
                particles[i].position += particles[i].velocity * h
            }

            // 2. Reset XPBD Lagrange multipliers for this substep.
            for i in distanceConstraints.indices {
                distanceConstraints[i].lambda = 0.0
            }

            // 3. Iteratively project distance and angle constraints.
            for _ in 0..<iters {
                for i in distanceConstraints.indices {
                    solveDistance(index: i, dt: h)
                }
                for ac in angleConstraints {
                    solveAngleLimit(ac)
                }
            }

            // 4. Derive velocities from corrected positions.
            let invH = 1.0 / h
            for i in particles.indices {
                if particles[i].isPinned { continue }
                particles[i].velocity = (particles[i].position - particles[i].prevPosition) * invH
            }
        }
    }

    private mutating func solveDistance(index: Int, dt: Double) {
        var c = distanceConstraints[index]
        let pA = particles[c.indexA]
        let pB = particles[c.indexB]
        let wSum = pA.invMass + pB.invMass
        if wSum <= 0 { return }

        let delta = pB.position - pA.position
        let dist = delta.length
        if dist < 1e-12 { return }

        let error = dist - c.restLength
        let alphaTilde = c.compliance / (dt * dt)
        let dLambda = (-error - alphaTilde * c.lambda) / (wSum + alphaTilde)
        c.lambda += dLambda
        distanceConstraints[index] = c

        let dir = delta * (1.0 / dist)
        let corr = dir * dLambda
        if !pA.isPinned {
            particles[c.indexA].position -= corr * pA.invMass
        }
        if !pB.isPinned {
            particles[c.indexB].position += corr * pB.invMass
        }
    }

    private mutating func solveAngleLimit(_ ac: AngleLimitConstraint) {
        let pPrev = particles[ac.prevIndex]
        let pPivot = particles[ac.pivotIndex]
        let pNext = particles[ac.nextIndex]

        let vIn = pPivot.position - pPrev.position
        let vOut = pNext.position - pPivot.position
        if vIn.lengthSq < 1e-12 || vOut.lengthSq < 1e-12 { return }

        let angle = signedAngle(from: vIn, to: vOut)
        let clamped = max(ac.minAngle, min(ac.maxAngle, angle))
        let correction = clamped - angle
        if abs(correction) < 1e-9 { return }

        let wPrev = pPrev.invMass
        let wNext = pNext.invMass
        let wSum = wPrev + wNext
        if wSum <= 0 { return }

        // Rotate vOut by +shareNext * correction and vIn (around pivot) by -sharePrev * correction
        // to preserve exact link lengths while removing the excess bend.
        let shareNext = wNext / wSum
        let sharePrev = wPrev / wSum

        if !pNext.isPinned {
            let rotatedOut = vOut.rotated(by: correction * shareNext)
            particles[ac.nextIndex].position = pPivot.position + rotatedOut
        }
        if !pPrev.isPinned {
            let fromPivotToPrev = pPrev.position - pPivot.position
            let rotatedBack = fromPivotToPrev.rotated(by: -correction * sharePrev)
            particles[ac.prevIndex].position = pPivot.position + rotatedBack
        }
    }

    public func maxDistanceError() -> Double {
        var maxErr = 0.0
        for c in distanceConstraints {
            let d = (particles[c.indexB].position - particles[c.indexA].position).length
            maxErr = max(maxErr, abs(d - c.restLength))
        }
        return maxErr
    }

    public func maxAngleViolation() -> Double {
        var maxViol = 0.0
        for ac in angleConstraints {
            let vIn = particles[ac.pivotIndex].position - particles[ac.prevIndex].position
            let vOut = particles[ac.nextIndex].position - particles[ac.pivotIndex].position
            let ang = signedAngle(from: vIn, to: vOut)
            if ang > ac.maxAngle { maxViol = max(maxViol, ang - ac.maxAngle) }
            if ang < ac.minAngle { maxViol = max(maxViol, ac.minAngle - ang) }
        }
        return maxViol
    }
}
