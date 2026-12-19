import Foundation
import simd

/// A Verlet particle storing current position, previous position, inverse mass, and collision radius.
public struct VerletParticle {
    public var name: String
    public var position: SIMD3<Float>
    public var prevPosition: SIMD3<Float>
    public var invMass: Float
    public var radius: Float

    public init(
        name: String,
        position: SIMD3<Float>,
        invMass: Float = 1.0,
        radius: Float = 0.05
    ) {
        self.name = name
        self.position = position
        self.prevPosition = position
        self.invMass = invMass
        self.radius = radius
    }

    public func velocity(dt: Float) -> SIMD3<Float> {
        guard dt > 1e-6 else { return .zero }
        return (position - prevPosition) / dt
    }
}

/// Hard or soft distance bone constraint connecting particle a and particle b.
public struct DistanceConstraint {
    public var a: Int
    public var b: Int
    public var restLength: Float
    public var stiffness: Float

    public init(a: Int, b: Int, restLength: Float, stiffness: Float = 1.0) {
        self.a = a
        self.b = b
        self.restLength = restLength
        self.stiffness = stiffness
    }
}

/// Angular bend-resistance constraint preventing limb/spine triplet (a, pivot, c) from collapsing below minAngleRad.
public struct BendConstraint {
    public var a: Int
    public var pivot: Int
    public var c: Int
    public var minAngleRad: Float
    public var stiffness: Float

    public init(a: Int, pivot: Int, c: Int, minAngleRad: Float, stiffness: Float = 0.35) {
        self.a = a
        self.pivot = pivot
        self.c = c
        self.minAngleRad = minAngleRad
        self.stiffness = stiffness
    }
}

/// Pin constraint fixing a particle to a world coordinate.
public struct PinConstraint {
    public var index: Int
    public var target: SIMD3<Float>

    public init(index: Int, target: SIMD3<Float>) {
        self.index = index
        self.target = target
    }
}

public struct RagdollConfig {
    public var gravity: SIMD3<Float>
    public var linearDrag: Float
    public var solverIterations: Int
    public var floorY: Float
    public var restitution: Float
    public var friction: Float
    public var bounceSleepSpeed: Float

    public init(
        gravity: SIMD3<Float> = SIMD3<Float>(0, -9.81, 0),
        linearDrag: Float = 0.25,
        solverIterations: Int = 12,
        floorY: Float = 0.0,
        restitution: Float = 0.22,
        friction: Float = 0.65,
        bounceSleepSpeed: Float = 0.35
    ) {
        self.gravity = gravity
        self.linearDrag = linearDrag
        self.solverIterations = solverIterations
        self.floorY = floorY
        self.restitution = restitution
        self.friction = friction
        self.bounceSleepSpeed = bounceSleepSpeed
    }
}

/// Verlet ragdoll simulation with iterative Gauss-Seidel distance/bend/pin solvers and Coulomb floor friction.
public struct RagdollWorld {
    public var particles: [VerletParticle]
    public var distanceConstraints: [DistanceConstraint]
    public var bendConstraints: [BendConstraint]
    public var pinConstraints: [PinConstraint]
    public var config: RagdollConfig

    public init(
        particles: [VerletParticle] = [],
        distanceConstraints: [DistanceConstraint] = [],
        bendConstraints: [BendConstraint] = [],
        pinConstraints: [PinConstraint] = [],
        config: RagdollConfig = RagdollConfig()
    ) {
        self.particles = particles
        self.distanceConstraints = distanceConstraints
        self.bendConstraints = bendConstraints
        self.pinConstraints = pinConstraints
        self.config = config
    }

    /// Builds a 7-node stick-figure ragdoll (head, chest, pelvis, 2 hands, 2 feet) standing on floorY.
    public static func makeStickFigure(
        standingAt origin: SIMD3<Float> = .zero,
        config: RagdollConfig = RagdollConfig()
    ) -> RagdollWorld {
        let r: Float = 0.05
        let headR: Float = 0.12
        let pts: [VerletParticle] = [
            VerletParticle(name: "head", position: origin + SIMD3<Float>(0.0, 1.72, 0.0), invMass: 1.0 / 5.0, radius: headR),
            VerletParticle(name: "chest", position: origin + SIMD3<Float>(0.0, 1.32, 0.0), invMass: 1.0 / 16.0, radius: r),
            VerletParticle(name: "pelvis", position: origin + SIMD3<Float>(0.0, 0.84, 0.0), invMass: 1.0 / 14.0, radius: r),
            VerletParticle(name: "leftHand", position: origin + SIMD3<Float>(-0.46, 1.08, 0.0), invMass: 1.0 / 3.0, radius: r),
            VerletParticle(name: "rightHand", position: origin + SIMD3<Float>(0.46, 1.08, 0.0), invMass: 1.0 / 3.0, radius: r),
            VerletParticle(name: "leftFoot", position: origin + SIMD3<Float>(-0.24, r, 0.0), invMass: 1.0 / 4.5, radius: r),
            VerletParticle(name: "rightFoot", position: origin + SIMD3<Float>(0.24, r, 0.0), invMass: 1.0 / 4.5, radius: r),
        ]

        func bone(_ a: Int, _ b: Int) -> DistanceConstraint {
            let d = simd_length(pts[a].position - pts[b].position)
            return DistanceConstraint(a: a, b: b, restLength: d, stiffness: 1.0)
        }

        let bones = [
            bone(0, 1), // head - chest
            bone(1, 2), // chest - pelvis
            bone(1, 3), // chest - leftHand
            bone(1, 4), // chest - rightHand
            bone(2, 5), // pelvis - leftFoot
            bone(2, 6), // pelvis - rightFoot
        ]

        // Bend resistance keeps spine and limb spreads from collapsing flat into degenerate overlaps
        let bends = [
            BendConstraint(a: 0, pivot: 1, c: 2, minAngleRad: 115.0 * Float.pi / 180.0, stiffness: 0.45),
            BendConstraint(a: 3, pivot: 1, c: 4, minAngleRad: 45.0 * Float.pi / 180.0, stiffness: 0.25),
            BendConstraint(a: 5, pivot: 2, c: 6, minAngleRad: 25.0 * Float.pi / 180.0, stiffness: 0.30),
        ]

        return RagdollWorld(
            particles: pts,
            distanceConstraints: bones,
            bendConstraints: bends,
            pinConstraints: [],
            config: config
        )
    }

    /// Applies an instantaneous velocity impulse to one particle (Verlet form: shift prevPosition).
    public mutating func applyImpulse(index: Int, deltaVelocity: SIMD3<Float>, dt: Float) {
        guard index >= 0 && index < particles.count, particles[index].invMass > 0 else { return }
        particles[index].prevPosition -= deltaVelocity * dt
    }

    /// Advances the Verlet system by dt seconds.
    public mutating func step(dt: Float) {
        guard dt > 1e-6 else { return }
        let damp = exp(-config.linearDrag * dt)
        let dt2 = dt * dt

        // 1. Verlet integration step (record unconstrained post-step velocity for impact restitution)
        var preFloorVel = [SIMD3<Float>](repeating: .zero, count: particles.count)
        for i in 0..<particles.count {
            if particles[i].invMass <= 0 { continue }
            let pos = particles[i].position
            let vel = (pos - particles[i].prevPosition) * damp
            particles[i].prevPosition = pos
            let nextPos = pos + vel + config.gravity * dt2
            particles[i].position = nextPos
            preFloorVel[i] = (nextPos - pos) / dt
        }

        // 2. Iterative Gauss-Seidel constraint projection
        let iters = max(1, config.solverIterations)
        for _ in 0..<iters {
            // Pin constraints
            for pin in pinConstraints {
                particles[pin.index].position = pin.target
                particles[pin.index].prevPosition = pin.target
            }

            // Angular bend-resistance constraints run before distance constraints so bone lengths stay exact
            for b in bendConstraints {
                let pA = particles[b.a].position
                let pP = particles[b.pivot].position
                let pC = particles[b.c].position
                let v1 = pA - pP
                let v2 = pC - pP
                let l1 = simd_length(v1)
                let l2 = simd_length(v2)
                if l1 < 1e-5 || l2 < 1e-5 { continue }

                let cosAngle = max(-1.0, min(1.0, simd_dot(v1, v2) / (l1 * l2)))
                let angle = acos(cosAngle)
                if angle < b.minAngleRad {
                    let targetChord = sqrt(max(0.0, l1 * l1 + l2 * l2 - 2.0 * l1 * l2 * cos(b.minAngleRad)))
                    let chordVec = pC - pA
                    let chordLen = simd_length(chordVec)
                    let pushDir: SIMD3<Float> = chordLen > 1e-5 ? (chordVec / chordLen) : SIMD3<Float>(1, 0, 0)
                    let needed = (targetChord - chordLen) * b.stiffness
                    let wA = particles[b.a].invMass
                    let wC = particles[b.c].invMass
                    let wSum = wA + wC
                    if wSum > 1e-8 && needed > 0 {
                        particles[b.a].position -= pushDir * needed * (wA / wSum)
                        particles[b.c].position += pushDir * needed * (wC / wSum)
                    }
                }
            }

            // Keep particles above floor during projection
            for i in 0..<particles.count {
                if particles[i].invMass <= 0 { continue }
                let minY = config.floorY + particles[i].radius
                if particles[i].position.y < minY {
                    particles[i].position.y = minY
                }
            }

            // Distance constraints last in each sweep so bone lengths converge tightly
            for c in distanceConstraints {
                let wA = particles[c.a].invMass
                let wB = particles[c.b].invMass
                let wSum = wA + wB
                if wSum <= 1e-8 { continue }

                let delta = particles[c.b].position - particles[c.a].position
                let dist = simd_length(delta)
                if dist < 1e-6 { continue }

                let diff = (dist - c.restLength) / dist
                let corr = delta * diff * c.stiffness
                particles[c.a].position += corr * (wA / wSum)
                particles[c.b].position -= corr * (wB / wSum)
            }
        }

        // Re-apply pin constraints and final floor clamp
        for pin in pinConstraints {
            particles[pin.index].position = pin.target
            particles[pin.index].prevPosition = pin.target
        }

        // 3. Ground-plane bounce and Coulomb friction
        for i in 0..<particles.count {
            if particles[i].invMass <= 0 { continue }
            let minY = config.floorY + particles[i].radius
            let p = particles[i].position
            let prevP = particles[i].prevPosition
            let postVel = (p - prevP) / dt

            let onFloor = p.y <= minY + 1e-4
            if onFloor {
                particles[i].position.y = minY
                // Use the more downward of unconstrained pre-clamp velocity and post-constraint velocity
                let vn = min(preFloorVel[i].y, postVel.y)
                var newVn: Float = 0.0
                var normalImpulse: Float = 0.0

                if vn < -config.bounceSleepSpeed && config.restitution > 0 {
                    newVn = -vn * config.restitution
                    normalImpulse = newVn - vn
                } else {
                    newVn = 0.0
                    normalImpulse = max(0.0, -vn)
                }

                // Coulomb friction: tangential velocity reduction capped at mu * normalImpulse
                let vt = SIMD3<Float>(postVel.x, 0, postVel.z)
                let vtSpeed = simd_length(vt)
                let maxFrictionDelta = config.friction * normalImpulse
                let newVt: SIMD3<Float>
                if vtSpeed <= maxFrictionDelta || vtSpeed < 1e-5 {
                    newVt = .zero
                } else {
                    newVt = vt * ((vtSpeed - maxFrictionDelta) / vtSpeed)
                }

                let newVel = SIMD3<Float>(newVt.x, newVn, newVt.z)
                particles[i].prevPosition = particles[i].position - newVel * dt
            }
        }
    }

    /// Maximum relative bone length error in percent across all distance constraints.
    public func maxBoneLengthErrorPercent() -> Float {
        var maxErr: Float = 0
        for c in distanceConstraints {
            let d = simd_length(particles[c.b].position - particles[c.a].position)
            let errPct = abs(d - c.restLength) / max(c.restLength, 1e-6) * 100.0
            maxErr = max(maxErr, errPct)
        }
        return maxErr
    }

    /// Total translational kinetic energy (Joules) of all dynamic particles.
    public func kineticEnergy(dt: Float) -> Float {
        var ke: Float = 0
        for p in particles where p.invMass > 0 {
            let mass = 1.0 / p.invMass
            let v = p.velocity(dt: dt)
            ke += 0.5 * mass * simd_dot(v, v)
        }
        return ke
    }

    /// Mass-weighted center of mass across dynamic particles.
    public func centerOfMass() -> SIMD3<Float> {
        var sum = SIMD3<Float>.zero
        var totalMass: Float = 0
        for p in particles where p.invMass > 0 {
            let m = 1.0 / p.invMass
            sum += p.position * m
            totalMass += m
        }
        return totalMass > 1e-6 ? sum / totalMass : .zero
    }
}
