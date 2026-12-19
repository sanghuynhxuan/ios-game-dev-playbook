import Foundation
import simd

public struct Capsule3D: Equatable {
    public var center: SIMD3<Float>
    public var radius: Float
    /// Half-length of the inner vertical line segment. Total height = 2 * (halfHeight + radius).
    public var halfHeight: Float

    public init(center: SIMD3<Float>, radius: Float = 0.35, halfHeight: Float = 0.55) {
        self.center = center
        self.radius = radius
        self.halfHeight = halfHeight
    }

    public var bottomSphereCenter: SIMD3<Float> { center - SIMD3(0, halfHeight, 0) }
    public var topSphereCenter: SIMD3<Float> { center + SIMD3(0, halfHeight, 0) }
    public var feetY: Float { center.y - halfHeight - radius }
    public var headY: Float { center.y + halfHeight + radius }
    public var totalHeight: Float { 2.0 * (halfHeight + radius) }
}

public struct Contact3D {
    /// Unit normal pointing from collider outward toward the capsule.
    public let normal: SIMD3<Float>
    public let penetration: Float
}

public enum Collider3D {
    case plane(point: SIMD3<Float>, normal: SIMD3<Float>)
    case aabb(min: SIMD3<Float>, max: SIMD3<Float>)
    /// Oriented bounding box. `basis` columns are orthonormal (right, up, forward).
    case obb(center: SIMD3<Float>, halfExtents: SIMD3<Float>, basis: simd_float3x3)

    /// Helper creating a ramp whose walkable top surface starts at `start` and extends `length` along +X
    /// at angle `slopeDeg` (positive = uphill, negative = downhill).
    public static func ramp(
        start: SIMD3<Float>,
        length: Float,
        width: Float = 4.0,
        slopeDeg: Float,
        thickness: Float = 0.5
    ) -> Collider3D {
        let rad = slopeDeg * .pi / 180.0
        let c = cos(rad)
        let s = sin(rad)
        let right = SIMD3<Float>(c, s, 0)
        let up = SIMD3<Float>(-s, c, 0)
        let forward = SIMD3<Float>(0, 0, 1)
        let topMid = start + right * (length * 0.5)
        let center = topMid - up * (thickness * 0.5)
        let basis = simd_float3x3(columns: (right, up, forward))
        return .obb(center: center, halfExtents: SIMD3(length * 0.5, thickness * 0.5, width * 0.5), basis: basis)
    }
}

public struct ControllerConfig {
    public var maxSlopeDeg: Float = 45.0
    public var stepHeight: Float = 0.35
    public var groundSnapDistance: Float = 0.30
    public var gravity: Float = 20.0
    public var jumpSpeed: Float = 7.5
    public var skinWidth: Float = 0.004
    public var maxSlideIterations: Int = 4

    public init() {}

    public var minWalkableNormalY: Float {
        cos(maxSlopeDeg * .pi / 180.0)
    }
}

public struct CharacterController3D {
    public var capsule: Capsule3D
    public var velocity: SIMD3<Float> = .zero
    public var isGrounded: Bool = false
    public var groundNormal: SIMD3<Float> = SIMD3(0, 1, 0)
    public var config: ControllerConfig

    public init(capsule: Capsule3D, config: ControllerConfig = ControllerConfig()) {
        self.capsule = capsule
        self.config = config
    }

    public mutating func move(
        wishVelocityXZ: SIMD3<Float>,
        jump: Bool = false,
        dt: Float,
        world: [Collider3D],
        enableGroundSnap: Bool = true
    ) {
        let wasGrounded = isGrounded
        var jumped = false

        velocity.x = wishVelocityXZ.x
        velocity.z = wishVelocityXZ.z

        if jump && isGrounded {
            velocity.y = config.jumpSpeed
            isGrounded = false
            jumped = true
        }

        // 1. Horizontal movement with collide-and-slide and stair auto-step-up.
        let horizDisp = SIMD3<Float>(velocity.x * dt, 0, velocity.z * dt)
        if simd_length_squared(horizDisp) > 1e-10 {
            moveHorizontal(disp: horizDisp, allowStepUp: wasGrounded && !jumped, world: world)
        }

        // 2. Vertical integration (gravity when airborne, or slight probe when grounded).
        if !isGrounded || jumped {
            velocity.y -= config.gravity * dt
            let vertDisp = SIMD3<Float>(0, velocity.y * dt, 0)
            moveVertical(disp: vertDisp, world: world)
        } else {
            // Check if walkable ground is still directly under feet.
            if let hit = castDown(from: capsule.center, maxDistance: config.skinWidth + 0.03, world: world),
               hit.normal.y >= config.minWalkableNormalY {
                capsule.center.y -= max(0, hit.distance - config.skinWidth)
                isGrounded = true
                groundNormal = hit.normal
                velocity.y = 0
            } else if enableGroundSnap {
                // Downward ground snap when walking off crests or downhill transitions.
                if let snapHit = castDown(from: capsule.center, maxDistance: config.groundSnapDistance, world: world),
                   snapHit.normal.y >= config.minWalkableNormalY {
                    capsule.center.y -= max(0, snapHit.distance - config.skinWidth)
                    isGrounded = true
                    groundNormal = snapHit.normal
                    velocity.y = 0
                } else {
                    isGrounded = false
                    velocity.y -= config.gravity * dt
                    moveVertical(disp: SIMD3(0, velocity.y * dt, 0), world: world)
                }
            } else {
                isGrounded = false
                velocity.y -= config.gravity * dt
                moveVertical(disp: SIMD3(0, velocity.y * dt, 0), world: world)
            }
        }
    }

    private mutating func moveHorizontal(disp: SIMD3<Float>, allowStepUp: Bool, world: [Collider3D]) {
        let maxSubStep = max(0.05, capsule.radius * 0.35)
        let totalLen = simd_length(disp)
        let substeps = max(1, Int(ceil(totalLen / maxSubStep)))
        var remaining = disp / Float(substeps)

        for _ in 0..<substeps {
            var stepDisp = remaining
            let startPos = capsule.center
            var hitNonWalkable = false

            for _ in 0..<config.maxSlideIterations {
                if simd_length_squared(stepDisp) < 1e-10 { break }
                capsule.center += stepDisp
                let contacts = queryContacts(capsule: capsule, world: world)
                if contacts.isEmpty {
                    stepDisp = .zero
                    break
                }

                // Resolve penetrations cleanly: walkable ramps lift the capsule vertically along the slope,
                // steep slopes push strictly horizontally so the character cannot climb them.
                var wallNormals: [SIMD3<Float>] = []
                for c in contacts {
                    if c.normal.y >= config.minWalkableNormalY {
                        let liftY = (c.penetration + config.skinWidth * 0.25) / max(config.minWalkableNormalY, c.normal.y)
                        capsule.center.y += liftY
                        groundNormal = c.normal
                    } else if c.normal.y > 0.01 {
                        // Steep non-walkable slope: push strictly horizontally so character cannot climb it.
                        hitNonWalkable = true
                        let horizN = simd_normalize(SIMD3<Float>(c.normal.x, 0, c.normal.z))
                        let denom = max(0.25, simd_dot(c.normal, horizN))
                        capsule.center += horizN * (c.penetration / denom + config.skinWidth * 0.25)
                        wallNormals.append(horizN)
                    } else {
                        hitNonWalkable = true
                        capsule.center += c.normal * (c.penetration + config.skinWidth * 0.25)
                        wallNormals.append(c.normal)
                    }
                }

                if wallNormals.isEmpty {
                    // Only hit walkable surfaces (e.g. climbing a 30-deg ramp); done with this substep.
                    stepDisp = .zero
                    break
                }

                // Project remaining velocity/displacement along wall planes for smooth corner sliding.
                var slideDisp = stepDisp
                for wn in wallNormals {
                    let into = simd_dot(slideDisp, wn)
                    if into < 0 {
                        slideDisp -= wn * into
                    }
                }
                if simd_dot(slideDisp, remaining) <= 0 {
                    stepDisp = .zero
                    break
                }
                // Apply remaining slide in the next iteration from the depenetrated position.
                stepDisp = slideDisp * 0.5
            }

            // If we hit a non-walkable obstacle (like a stair riser), test stair auto-step-up.
            if hitNonWalkable && allowStepUp && config.stepHeight > 0 {
                let normalProgress = simd_length(SIMD3<Float>(capsule.center.x - startPos.x, 0, capsule.center.z - startPos.z))
                if let steppedCenter = tryStepUp(from: startPos, horizStep: remaining, world: world) {
                    let stepProgress = simd_length(SIMD3<Float>(steppedCenter.x - startPos.x, 0, steppedCenter.z - startPos.z))
                    if stepProgress > normalProgress + 0.002 {
                        capsule.center = steppedCenter
                        isGrounded = true
                    }
                }
            }

            // Stop substeps early if completely blocked.
            let moved = simd_length(SIMD3<Float>(capsule.center.x - startPos.x, 0, capsule.center.z - startPos.z))
            if moved < 1e-5 {
                remaining = .zero
                break
            }
        }
    }

    private func tryStepUp(from startPos: SIMD3<Float>, horizStep: SIMD3<Float>, world: [Collider3D]) -> SIMD3<Float>? {
        var probe = capsule
        probe.center = startPos

        // 1. Lift probe upward checking headroom against ceilings.
        let liftSlices = 8
        let liftDelta = config.stepHeight / Float(liftSlices)
        var actualLift: Float = 0
        for _ in 0..<liftSlices {
            probe.center.y += liftDelta
            if !queryContacts(capsule: probe, world: world).isEmpty {
                probe.center.y -= liftDelta
                break
            }
            actualLift += liftDelta
        }
        if actualLift < 0.02 { return nil }

        // 2. Advance a lookahead probe far enough over the stair lip so the bottom pole samples the flat tread,
        //    preventing false rejection from a rounded capsule corner contact on the riser edge.
        let horizLen = simd_length(horizStep)
        let horizDir = simd_normalize(SIMD3<Float>(horizStep.x, 0, horizStep.z))
        let lookaheadDist = max(horizLen, capsule.radius * 0.75)
        probe.center += horizDir * lookaheadDist

        // Reject immediately if lookahead probe hits a ceiling or remains blocked by a tall wall.
        for c in queryContacts(capsule: probe, world: world) {
            if c.normal.y < -0.3 { return nil }
            if c.penetration > config.skinWidth * 2.0 { return nil }
        }

        // 3. Cast downward to verify a walkable step tread within stepHeight.
        guard let downHit = castDown(from: probe.center, maxDistance: actualLift + config.skinWidth, world: world) else {
            return nil
        }
        guard downHit.normal.y >= config.minWalkableNormalY else { return nil }

        let landedY = probe.center.y - max(0, downHit.distance - config.skinWidth)
        let rise = landedY - startPos.y
        if rise <= 0.005 || rise > config.stepHeight + 0.02 { return nil }

        // 4. Advance by the actual frame horizontal step at the stepped height and verify headroom.
        var finalProbe = capsule
        finalProbe.center = SIMD3<Float>(startPos.x + horizStep.x, landedY, startPos.z + horizStep.z)
        for c in queryContacts(capsule: finalProbe, world: world) {
            if c.normal.y < -0.3 { return nil }
            if c.penetration > config.skinWidth * 2.0 {
                finalProbe.center += c.normal * c.penetration
            }
        }
        // Reject if any ceiling or deep overlap remains after settling.
        for c in queryContacts(capsule: finalProbe, world: world) {
            if c.penetration > config.skinWidth * 2.5 { return nil }
        }
        return finalProbe.center
    }

    private mutating func moveVertical(disp: SIMD3<Float>, world: [Collider3D]) {
        let maxSub = max(0.05, capsule.radius * 0.35)
        let steps = max(1, Int(ceil(abs(disp.y) / maxSub)))
        let slice = disp / Float(steps)
        isGrounded = false

        for _ in 0..<steps {
            capsule.center += slice
            let contacts = queryContacts(capsule: capsule, world: world)
            if contacts.isEmpty { continue }

            for c in contacts {
                capsule.center += c.normal * (c.penetration + config.skinWidth * 0.25)
                if c.normal.y >= config.minWalkableNormalY && velocity.y <= 0 {
                    isGrounded = true
                    groundNormal = c.normal
                    velocity.y = 0
                } else if c.normal.y < -0.5 && velocity.y > 0 {
                    // Hit ceiling while jumping.
                    velocity.y = 0
                } else if c.normal.y > 0.01 && c.normal.y < config.minWalkableNormalY {
                    // Sliding down a steep non-walkable slope: project velocity along slope.
                    let into = simd_dot(velocity, c.normal)
                    if into < 0 { velocity -= c.normal * into }
                }
            }
            if isGrounded { break }
        }
    }

    private struct DownCastHit {
        let distance: Float
        let normal: SIMD3<Float>
    }

    private func castDown(from startCenter: SIMD3<Float>, maxDistance: Float, world: [Collider3D]) -> DownCastHit? {
        let samples = max(8, Int(ceil(maxDistance / 0.02)))
        let stepY = maxDistance / Float(samples)
        var probe = capsule
        probe.center = startCenter

        for i in 1...samples {
            probe.center.y = startCenter.y - Float(i) * stepY
            let contacts = queryContacts(capsule: probe, world: world)
            if !contacts.isEmpty {
                // Pick the most upward-facing contact.
                if let best = contacts.max(by: { $0.normal.y < $1.normal.y }) {
                    let exactDist = max(0, Float(i) * stepY - best.penetration / max(0.2, best.normal.y))
                    return DownCastHit(distance: exactDist, normal: best.normal)
                }
            }
        }
        return nil
    }

    public func queryContacts(capsule: Capsule3D, world: [Collider3D]) -> [Contact3D] {
        var result: [Contact3D] = []
        for collider in world {
            if let c = collideCapsule(capsule, with: collider) {
                result.append(c)
            }
        }
        return result
    }
}

// MARK: - Analytic 3D Capsule Collision Queries

public func collideCapsule(_ cap: Capsule3D, with collider: Collider3D) -> Contact3D? {
    switch collider {
    case let .plane(point, rawNormal):
        let n = simd_normalize(rawNormal)
        let d0 = simd_dot(cap.bottomSphereCenter - point, n)
        let d1 = simd_dot(cap.topSphereCenter - point, n)
        let minD = min(d0, d1)
        if minD >= cap.radius { return nil }
        return Contact3D(normal: n, penetration: cap.radius - minD)

    case let .aabb(bMin, bMax):
        let center = (bMin + bMax) * 0.5
        let half = (bMax - bMin) * 0.5
        return collideSegmentLocalAABB(
            a: cap.bottomSphereCenter - center,
            b: cap.topSphereCenter - center,
            radius: cap.radius,
            halfExtents: half
        )

    case let .obb(center, halfExtents, basis):
        let invBasis = basis.transpose
        let localA = invBasis * (cap.bottomSphereCenter - center)
        let localB = invBasis * (cap.topSphereCenter - center)
        guard let localContact = collideSegmentLocalAABB(
            a: localA,
            b: localB,
            radius: cap.radius,
            halfExtents: halfExtents
        ) else { return nil }
        let worldNormal = simd_normalize(basis * localContact.normal)
        return Contact3D(normal: worldNormal, penetration: localContact.penetration)
    }
}

/// Exact closest-point and overlap query between a 3D line segment [a, b] (capsule core)
/// and a centered AABB [-h, +h].
private func collideSegmentLocalAABB(
    a: SIMD3<Float>,
    b: SIMD3<Float>,
    radius: Float,
    halfExtents h: SIMD3<Float>
) -> Contact3D? {
    let d = b - a

    // 1. Slab test to check if the segment core intersects the box interior.
    var tMin: Float = 0.0
    var tMax: Float = 1.0
    var intersectsInterior = true
    for k in 0..<3 {
        if abs(d[k]) < 1e-7 {
            if a[k] < -h[k] || a[k] > h[k] {
                intersectsInterior = false
                break
            }
        } else {
            let invD = 1.0 / d[k]
            var t1 = (-h[k] - a[k]) * invD
            var t2 = (h[k] - a[k]) * invD
            if t1 > t2 { swap(&t1, &t2) }
            tMin = max(tMin, t1)
            tMax = min(tMax, t2)
            if tMin > tMax {
                intersectsInterior = false
                break
            }
        }
    }

    if intersectsInterior {
        let tMid = 0.5 * (tMin + tMax)
        let p = a + d * tMid
        var bestAxis = 0
        var minMargin = Float.greatestFiniteMagnitude
        for k in 0..<3 {
            let margin = h[k] - abs(p[k])
            if margin < minMargin {
                minMargin = margin
                bestAxis = k
            }
        }
        var n = SIMD3<Float>.zero
        n[bestAxis] = p[bestAxis] >= 0 ? 1.0 : -1.0
        return Contact3D(normal: n, penetration: minMargin + radius)
    }

    // 2. Segment is outside the box: collect exact piecewise-quadratic breakpoints on [0, 1].
    var ts: [Float] = [0.0, 1.0]
    ts.reserveCapacity(8)
    for k in 0..<3 {
        if abs(d[k]) > 1e-7 {
            let invD = 1.0 / d[k]
            let tNeg = (-h[k] - a[k]) * invD
            let tPos = (h[k] - a[k]) * invD
            if tNeg > 0.0 && tNeg < 1.0 { ts.append(tNeg) }
            if tPos > 0.0 && tPos < 1.0 { ts.append(tPos) }
        }
    }
    ts.sort()

    var bestDistSq = Float.greatestFiniteMagnitude
    var bestP = a
    var bestClamped = a

    func evalAt(_ t: Float) {
        let p = a + d * t
        let q = simd_clamp(p, -h, h)
        let diff = p - q
        let dSq = simd_length_squared(diff)
        if dSq < bestDistSq {
            bestDistSq = dSq
            bestP = p
            bestClamped = q
        }
    }

    for i in 0..<(ts.count - 1) {
        let tL = ts[i]
        let tR = ts[i + 1]
        evalAt(tL)
        if tR - tL < 1e-6 { continue }
        let tMid = 0.5 * (tL + tR)
        let pMid = a + d * tMid
        var num: Float = 0
        var den: Float = 0
        for k in 0..<3 {
            if pMid[k] < -h[k] {
                num += d[k] * (a[k] + h[k])
                den += d[k] * d[k]
            } else if pMid[k] > h[k] {
                num += d[k] * (a[k] - h[k])
                den += d[k] * d[k]
            }
        }
        if den > 1e-10 {
            let tStar = max(tL, min(tR, -num / den))
            evalAt(tStar)
        }
    }
    evalAt(1.0)

    if bestDistSq >= radius * radius { return nil }
    let dist = sqrt(bestDistSq)
    if dist < 1e-6 {
        return Contact3D(normal: SIMD3(0, 1, 0), penetration: radius)
    }
    let normal = (bestP - bestClamped) / dist
    return Contact3D(normal: normal, penetration: radius - dist)
}
