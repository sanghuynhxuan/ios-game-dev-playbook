import Foundation
import simd

/// Sphere collider attached to the character body (head, chest, torso, hips).
public struct SphereCollider {
    public var center: SIMD3<Float>
    public var radius: Float

    public init(center: SIMD3<Float>, radius: Float) {
        self.center = center
        self.radius = max(radius, 0.0)
    }
}

/// Tuning parameters for a Verlet spring-bone secondary motion chain.
public struct SpringBoneConfig {
    public var stiffness: Float          // Rest-pose spring acceleration coefficient (1/s^2)
    public var damping: Float            // Exponential velocity drag (1/s)
    public var gravity: SIMD3<Float>     // World gravity acceleration (m/s^2)
    public var wind: SIMD3<Float>        // External wind acceleration (m/s^2)
    public var nodeRadius: Float         // Collision radius added to each dynamic bone node (m)
    public var maxSubstepDt: Float       // Sub-stepping cap for frame-hitch stability (s)
    public var constraintIterations: Int // Symmetric PBD relaxation passes per substep

    public init(
        stiffness: Float = 24.0,
        damping: Float = 4.5,
        gravity: SIMD3<Float> = SIMD3<Float>(0, -9.81, 0),
        wind: SIMD3<Float> = .zero,
        nodeRadius: Float = 0.015,
        maxSubstepDt: Float = 1.0 / 120.0,
        constraintIterations: Int = 8
    ) {
        self.stiffness = stiffness
        self.damping = damping
        self.gravity = gravity
        self.wind = wind
        self.nodeRadius = max(nodeRadius, 0.0)
        self.maxSubstepDt = max(maxSubstepDt, 1e-4)
        self.constraintIterations = max(constraintIterations, 1)
    }
}

/// Inertial Verlet spring-bone chain for hair, capes, scarves, and pendants.
/// Driven by an animated parent root transform (position + rotation) with symmetric PBD
/// distance relaxation, exact final segment lengths, and analytic sphere-collider push-out.
public struct SpringBoneChain {
    public private(set) var positions: [SIMD3<Float>]
    public private(set) var prevPositions: [SIMD3<Float>]
    public let restLengths: [Float]
    public let localRestDirs: [SIMD3<Float>]
    public var config: SpringBoneConfig
    public var colliders: [SphereCollider]

    private var lastRootPos: SIMD3<Float>
    private var lastRootRot: simd_quatf

    /// Initializes a spring-bone chain from a root transform and per-segment rest lengths/directions.
    public init(
        rootPosition: SIMD3<Float>,
        rootRotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        segmentLengths: [Float],
        localRestDirection: SIMD3<Float> = SIMD3<Float>(0, -1, 0),
        config: SpringBoneConfig = SpringBoneConfig(),
        colliders: [SphereCollider] = []
    ) {
        precondition(!segmentLengths.isEmpty, "SpringBoneChain needs at least one segment")
        let unitLocal = SpringBoneChain.safeNormalize(localRestDirection, fallback: SIMD3<Float>(0, -1, 0))
        let rot = simd_normalize(rootRotation)
        let worldDir = simd_act(rot, unitLocal)

        var pos: [SIMD3<Float>] = [rootPosition]
        var cur = rootPosition
        for l in segmentLengths {
            let safeL = max(l, 1e-4)
            cur += worldDir * safeL
            pos.append(cur)
        }

        self.positions = pos
        self.prevPositions = pos
        self.restLengths = segmentLengths.map { max($0, 1e-4) }
        self.localRestDirs = [SIMD3<Float>](repeating: unitLocal, count: segmentLengths.count)
        self.config = config
        self.colliders = colliders
        self.lastRootPos = rootPosition
        self.lastRootRot = rot
    }

    public var nodeCount: Int { positions.count }

    public var tipPosition: SIMD3<Float> { positions[positions.count - 1] }

    /// Maximum segment length deviation across the entire chain.
    public func maxLengthError() -> Float {
        var maxErr: Float = 0.0
        for i in 0..<restLengths.count {
            let d = simd_length(positions[i + 1] - positions[i])
            maxErr = max(maxErr, abs(d - restLengths[i]))
        }
        return maxErr
    }

    /// Approximate average dynamic node speed (m/s) given the reference substep dt.
    public func meanNodeSpeed(referenceDt: Float) -> Float {
        let dt = max(referenceDt, 1e-5)
        var sum: Float = 0.0
        for i in 1..<positions.count {
            sum += simd_length(positions[i] - prevPositions[i]) / dt
        }
        return sum / Float(max(positions.count - 1, 1))
    }

    /// Advances the spring chain by `dt` toward the new animated root transform.
    /// Automatically substeps large `dt` values to stay numerically stable across frame hitches.
    public mutating func step(
        rootPosition: SIMD3<Float>,
        rootRotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        dt: Float
    ) {
        let safeDt = max(dt, 0.0)
        let targetRot = simd_normalize(rootRotation)
        if safeDt <= 1e-7 {
            positions[0] = rootPosition
            prevPositions[0] = rootPosition
            lastRootPos = rootPosition
            lastRootRot = targetRot
            return
        }

        let subSteps = max(1, Int(ceil(safeDt / config.maxSubstepDt)))
        let subDt = safeDt / Float(subSteps)
        let damp = exp(-config.damping * subDt)
        let dt2 = subDt * subDt

        let startPos = lastRootPos
        let startRot = lastRootRot
        var alignedEndRot = targetRot
        if simd_dot(startRot.vector, alignedEndRot.vector) < 0.0 {
            alignedEndRot = simd_quatf(vector: -alignedEndRot.vector)
        }

        for s in 1...subSteps {
            let u = Float(s) / Float(subSteps)
            let subRootPos = simd_mix(startPos, rootPosition, SIMD3<Float>(repeating: u))
            let subRootRot = simd_slerp(startRot, alignedEndRot, u)

            // Snapshot pre-step chain to evaluate rest targets cleanly without sequential bias.
            let oldPositions = positions
            prevPositions[0] = positions[0]
            positions[0] = subRootPos

            // 1. Inertial Verlet integration with rest-pose stiffness pullback, gravity, and wind.
            var restAnchor = subRootPos
            for i in 1..<positions.count {
                let worldRestDir = simd_act(subRootRot, localRestDirs[i - 1])
                restAnchor += worldRestDir * restLengths[i - 1]

                let curr = oldPositions[i]
                let vel = (curr - prevPositions[i]) * damp
                let stiffnessAccel = (restAnchor - curr) * config.stiffness
                let accel = config.gravity + config.wind + stiffnessAccel

                prevPositions[i] = curr
                positions[i] = curr + vel + accel * dt2
            }

            // 2. Symmetric PBD distance relaxation + sphere collider push-out (momentum-conserving).
            for _ in 0..<config.constraintIterations {
                positions[0] = subRootPos
                for i in 1..<positions.count {
                    let a = positions[i - 1]
                    let b = positions[i]
                    let delta = b - a
                    let dist = simd_length(delta)
                    let length = restLengths[i - 1]
                    if dist > 1e-6 {
                        let corr = delta * ((dist - length) / dist)
                        if i == 1 {
                            // Root is pinned (invMass = 0)
                            positions[1] = b - corr
                        } else {
                            // Equal mass interior nodes split correction 50/50
                            positions[i - 1] = a + corr * 0.5
                            positions[i] = b - corr * 0.5
                        }
                    } else {
                        let fallback = simd_act(subRootRot, localRestDirs[i - 1])
                        positions[i] = a + fallback * length
                    }
                }

                // Sphere collider push-out during relaxation so upstream nodes react naturally.
                if !colliders.isEmpty {
                    for i in 1..<positions.count {
                        var p = positions[i]
                        for c in colliders {
                            let padR = c.radius + config.nodeRadius + 1.5e-4
                            let toNode = p - c.center
                            let distC = simd_length(toNode)
                            if distC < padR {
                                let dir = SpringBoneChain.safeNormalize(
                                    toNode,
                                    fallback: simd_act(subRootRot, localRestDirs[i - 1])
                                )
                                p = c.center + dir * padR
                            }
                        }
                        positions[i] = p
                    }
                }
            }

            // 3. Final exact length + sphere-shell projection pass (guarantees <1e-4 length & zero clip).
            positions[0] = subRootPos
            for i in 1..<positions.count {
                let parent = positions[i - 1]
                let length = restLengths[i - 1]
                let fallback = simd_act(subRootRot, localRestDirs[i - 1])
                var p = parent + SpringBoneChain.safeNormalize(positions[i] - parent, fallback: fallback) * length

                for c in colliders {
                    let padR = c.radius + config.nodeRadius + 1.5e-4
                    if simd_length(p - c.center) < padR {
                        p = SpringBoneChain.projectOutsideSphereOnBoneShell(
                            parent: parent,
                            length: length,
                            candidate: p,
                            sphereCenter: c.center,
                            sphereRadius: padR,
                            fallbackDir: fallback
                        )
                    }
                }
                positions[i] = p
            }
        }

        lastRootPos = rootPosition
        lastRootRot = targetRot
    }

    /// Finds the point on the circle intersecting sphere(parent, length) and sphere(center, radius),
    /// simultaneously satisfying exact bone length AND strict non-penetration.
    private static func projectOutsideSphereOnBoneShell(
        parent: SIMD3<Float>,
        length: Float,
        candidate: SIMD3<Float>,
        sphereCenter: SIMD3<Float>,
        sphereRadius: Float,
        fallbackDir: SIMD3<Float>
    ) -> SIMD3<Float> {
        let pToC = sphereCenter - parent
        let d = simd_length(pToC)
        if d > 1e-5 && sphereRadius < (d + length - 1e-5) && abs(d - length) < sphereRadius {
            let u = pToC / d
            let a = (d * d + length * length - sphereRadius * sphereRadius) / (2.0 * d)
            let h = sqrt(max(0.0, length * length - a * a))

            let candRel = candidate - parent
            let perp = candRel - u * simd_dot(candRel, u)
            let v: SIMD3<Float>
            if simd_length(perp) > 1e-5 {
                v = simd_normalize(perp)
            } else {
                let ref = abs(u.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(0, 0, 1)
                v = safeNormalize(simd_cross(u, ref), fallback: fallbackDir)
            }
            return parent + u * a + v * h
        }
        let radial = safeNormalize(candidate - sphereCenter, fallback: fallbackDir)
        return sphereCenter + radial * sphereRadius
    }

    @inline(__always)
    private static func safeNormalize(_ v: SIMD3<Float>, fallback: SIMD3<Float>) -> SIMD3<Float> {
        let l = simd_length(v)
        return l > 1e-6 ? (v / l) : fallback
    }
}
