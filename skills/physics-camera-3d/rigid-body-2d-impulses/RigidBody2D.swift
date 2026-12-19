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
        if len < 1e-12 { return .zero }
        return Vec2(x / len, y / len)
    }

    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static prefix func - (v: Vec2) -> Vec2 { Vec2(-v.x, -v.y) }
    public static func * (v: Vec2, s: Double) -> Vec2 { Vec2(v.x * s, v.y * s) }
    public static func * (s: Double, v: Vec2) -> Vec2 { Vec2(v.x * s, v.y * s) }
    public static func += (a: inout Vec2, b: Vec2) { a = a + b }
    public static func -= (a: inout Vec2, b: Vec2) { a = a - b }
}

public func dot(_ a: Vec2, _ b: Vec2) -> Double {
    a.x * b.x + a.y * b.y
}

public enum Shape2D {
    case circle(radius: Double)
    case aabb(halfExtents: Vec2)
}

public struct RigidBody2D {
    public var position: Vec2
    public var velocity: Vec2
    public var force: Vec2
    public let mass: Double
    public let invMass: Double
    public var restitution: Double
    public var staticFriction: Double
    public var dynamicFriction: Double
    public var shape: Shape2D

    public init(
        position: Vec2,
        velocity: Vec2 = .zero,
        mass: Double,
        restitution: Double = 0.2,
        staticFriction: Double = 0.5,
        dynamicFriction: Double = 0.35,
        shape: Shape2D
    ) {
        self.position = position
        self.velocity = velocity
        self.force = .zero
        if mass <= 0 || !mass.isFinite {
            self.mass = 0
            self.invMass = 0
        } else {
            self.mass = mass
            self.invMass = 1.0 / mass
        }
        self.restitution = max(0.0, min(1.0, restitution))
        self.staticFriction = max(0.0, staticFriction)
        self.dynamicFriction = max(0.0, dynamicFriction)
        self.shape = shape
    }

    public var isStatic: Bool { invMass == 0 }
}

public struct ContactManifold {
    public let indexA: Int
    public let indexB: Int
    /// Unit normal pointing from body A toward body B.
    public let normal: Vec2
    public let penetration: Double
}

public struct SolverConfig {
    public var gravity: Vec2 = Vec2(0, -9.81)
    public var iterations: Int = 12
    /// Closing speeds below this threshold use zero restitution to stop micro-bounce jitter.
    public var restitutionThreshold: Double = 1.0
    /// Penetration allowed before positional correction applies.
    public var penetrationSlop: Double = 0.005
    /// Fraction of excess penetration corrected per step (0 to 1).
    public var correctionPercent: Double = 0.45
    /// Number of positional projection passes per step.
    public var positionIterations: Int = 3

    public init() {}
}

public struct PhysicsWorld2D {
    public var bodies: [RigidBody2D] = []
    public var config: SolverConfig

    public init(config: SolverConfig = SolverConfig()) {
        self.config = config
    }

    @discardableResult
    public mutating func addBody(_ body: RigidBody2D) -> Int {
        bodies.append(body)
        return bodies.count - 1
    }

    public mutating func step(dt: Double) {
        // 1. Integrate forces into velocities (semi-implicit Euler).
        for i in bodies.indices {
            if bodies[i].isStatic {
                bodies[i].force = .zero
                continue
            }
            let accel = config.gravity + bodies[i].force * bodies[i].invMass
            bodies[i].velocity += accel * dt
            bodies[i].force = .zero
        }

        // 2. Narrowphase contact generation (includes touching contacts within a small skin).
        let manifolds = detectContacts(touchSkin: 1e-4)

        // 3. Sequential impulse velocity solver (normal + Coulomb friction) before position update.
        let iters = max(1, config.iterations)
        for iter in 0..<iters {
            for m in manifolds {
                resolveVelocity(m, applyRestitution: iter == 0)
            }
        }

        // 4. Integrate positions using solved velocities.
        for i in bodies.indices {
            if bodies[i].isStatic { continue }
            bodies[i].position += bodies[i].velocity * dt
        }

        // 5. Slop-based positional correction on post-integration overlaps.
        if config.correctionPercent > 0 && config.positionIterations > 0 {
            for _ in 0..<config.positionIterations {
                let postManifolds = detectContacts(touchSkin: 0.0)
                for m in postManifolds {
                    resolvePosition(m)
                }
            }
        }
    }

    public func detectContacts(touchSkin: Double = 0.0) -> [ContactManifold] {
        var result: [ContactManifold] = []
        let n = bodies.count
        guard n >= 2 else { return result }
        for i in 0..<(n - 1) {
            for j in (i + 1)..<n {
                if bodies[i].isStatic && bodies[j].isStatic { continue }
                if let manifold = collide(indexA: i, indexB: j, touchSkin: touchSkin) {
                    result.append(manifold)
                }
            }
        }
        return result
    }

    public func maxPenetration() -> Double {
        var maxPen = 0.0
        for m in detectContacts() {
            if m.penetration > maxPen { maxPen = m.penetration }
        }
        return maxPen
    }

    private mutating func resolveVelocity(_ m: ContactManifold, applyRestitution: Bool) {
        var a = bodies[m.indexA]
        var b = bodies[m.indexB]
        let invMassSum = a.invMass + b.invMass
        if invMassSum <= 0 { return }

        let rv = b.velocity - a.velocity
        let velAlongNormal = dot(rv, m.normal)
        if velAlongNormal > 0 { return }

        var e = applyRestitution ? min(a.restitution, b.restitution) : 0.0
        if -velAlongNormal < config.restitutionThreshold {
            e = 0.0
        }

        let j = -(1.0 + e) * velAlongNormal / invMassSum
        let impulse = m.normal * j
        a.velocity -= impulse * a.invMass
        b.velocity += impulse * b.invMass

        // Coulomb static and dynamic friction along contact tangent.
        let rvAfter = b.velocity - a.velocity
        let tangentRaw = rvAfter - m.normal * dot(rvAfter, m.normal)
        let tangentLenSq = tangentRaw.lengthSq
        if tangentLenSq > 1e-12 {
            let tangent = tangentRaw * (1.0 / sqrt(tangentLenSq))
            let jt = -dot(rvAfter, tangent) / invMassSum
            let muStatic = sqrt(a.staticFriction * b.staticFriction)
            let muDynamic = sqrt(a.dynamicFriction * b.dynamicFriction)

            let frictionImpulse: Vec2
            if abs(jt) <= j * muStatic {
                frictionImpulse = tangent * jt
            } else {
                let sign = jt < 0 ? -1.0 : 1.0
                frictionImpulse = tangent * (sign * j * muDynamic)
            }
            a.velocity -= frictionImpulse * a.invMass
            b.velocity += frictionImpulse * b.invMass
        }

        bodies[m.indexA] = a
        bodies[m.indexB] = b
    }

    private mutating func resolvePosition(_ m: ContactManifold) {
        let a = bodies[m.indexA]
        let b = bodies[m.indexB]
        let invMassSum = a.invMass + b.invMass
        if invMassSum <= 0 { return }

        let excess = max(0.0, m.penetration - config.penetrationSlop)
        if excess <= 0 { return }
        let corrMag = (excess / invMassSum) * config.correctionPercent
        let correction = m.normal * corrMag
        bodies[m.indexA].position -= correction * a.invMass
        bodies[m.indexB].position += correction * b.invMass
    }

    private func collide(indexA: Int, indexB: Int, touchSkin: Double = 0.0) -> ContactManifold? {
        let a = bodies[indexA]
        let b = bodies[indexB]
        switch (a.shape, b.shape) {
        case let (.circle(rA), .circle(rB)):
            return collideCircleCircle(indexA, a.position, rA, indexB, b.position, rB, touchSkin: touchSkin)
        case let (.aabb(hA), .aabb(hB)):
            return collideAABBAABB(indexA, a.position, hA, indexB, b.position, hB, touchSkin: touchSkin)
        case let (.circle(rA), .aabb(hB)):
            return collideCircleAABB(circleIdx: indexA, cPos: a.position, radius: rA, boxIdx: indexB, bPos: b.position, half: hB, flip: false, touchSkin: touchSkin)
        case let (.aabb(hA), .circle(rB)):
            return collideCircleAABB(circleIdx: indexB, cPos: b.position, radius: rB, boxIdx: indexA, bPos: a.position, half: hA, flip: true, touchSkin: touchSkin)
        }
    }

    private func collideCircleCircle(
        _ iA: Int, _ pA: Vec2, _ rA: Double,
        _ iB: Int, _ pB: Vec2, _ rB: Double,
        touchSkin: Double
    ) -> ContactManifold? {
        let delta = pB - pA
        let rSum = rA + rB
        let limit = rSum + touchSkin
        let distSq = delta.lengthSq
        if distSq >= limit * limit { return nil }
        let dist = sqrt(distSq)
        if dist < 1e-12 {
            return ContactManifold(indexA: iA, indexB: iB, normal: Vec2(0, 1), penetration: rSum)
        }
        return ContactManifold(indexA: iA, indexB: iB, normal: delta * (1.0 / dist), penetration: max(0.0, rSum - dist))
    }

    private func collideAABBAABB(
        _ iA: Int, _ pA: Vec2, _ hA: Vec2,
        _ iB: Int, _ pB: Vec2, _ hB: Vec2,
        touchSkin: Double
    ) -> ContactManifold? {
        let delta = pB - pA
        let overlapX = (hA.x + hB.x) - abs(delta.x)
        if overlapX < -touchSkin { return nil }
        let overlapY = (hA.y + hB.y) - abs(delta.y)
        if overlapY < -touchSkin { return nil }
        if touchSkin == 0.0 && (overlapX <= 0 || overlapY <= 0) { return nil }

        if overlapX < overlapY {
            let nx = delta.x < 0 ? -1.0 : 1.0
            return ContactManifold(indexA: iA, indexB: iB, normal: Vec2(nx, 0), penetration: max(0.0, overlapX))
        } else {
            let ny = delta.y < 0 ? -1.0 : 1.0
            return ContactManifold(indexA: iA, indexB: iB, normal: Vec2(0, ny), penetration: max(0.0, overlapY))
        }
    }

    private func collideCircleAABB(
        circleIdx: Int, cPos: Vec2, radius: Double,
        boxIdx: Int, bPos: Vec2, half: Vec2,
        flip: Bool,
        touchSkin: Double
    ) -> ContactManifold? {
        let rel = cPos - bPos
        let clamped = Vec2(
            max(-half.x, min(half.x, rel.x)),
            max(-half.y, min(half.y, rel.y))
        )
        let diff = rel - clamped
        let distSq = diff.lengthSq

        // Circle center outside AABB.
        if distSq > 1e-12 {
            let limit = radius + touchSkin
            if distSq >= limit * limit { return nil }
            let dist = sqrt(distSq)
            // Normal from box to circle is diff / dist; normal from circle to box is -diff / dist.
            let boxToCircle = diff * (1.0 / dist)
            let normal = flip ? boxToCircle : -boxToCircle
            let iA = flip ? boxIdx : circleIdx
            let iB = flip ? circleIdx : boxIdx
            return ContactManifold(indexA: iA, indexB: iB, normal: normal, penetration: max(0.0, radius - dist))
        }

        // Circle center is inside AABB: push out along nearest face.
        let dx = half.x - abs(rel.x)
        let dy = half.y - abs(rel.y)
        let boxToCircle: Vec2
        let pen: Double
        if dx < dy {
            boxToCircle = Vec2(rel.x < 0 ? -1.0 : 1.0, 0)
            pen = dx + radius
        } else {
            boxToCircle = Vec2(0, rel.y < 0 ? -1.0 : 1.0)
            pen = dy + radius
        }
        let normal = flip ? boxToCircle : -boxToCircle
        let iA = flip ? boxIdx : circleIdx
        let iB = flip ? circleIdx : boxIdx
        return ContactManifold(indexA: iA, indexB: iB, normal: normal, penetration: pen)
    }
}
