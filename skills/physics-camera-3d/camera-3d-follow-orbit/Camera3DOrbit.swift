import Foundation
import simd

public struct AABB3D: Equatable {
    public var min: SIMD3<Float>
    public var max: SIMD3<Float>

    public init(min: SIMD3<Float>, max: SIMD3<Float>) {
        self.min = min
        self.max = max
    }

    /// Shortest Euclidean distance from a point to the box surface (0 if inside).
    public func distance(to point: SIMD3<Float>) -> Float {
        let clamped = simd_clamp(point, min, max)
        return simd_length(point - clamped)
    }

    public func contains(_ point: SIMD3<Float>) -> Bool {
        point.x >= min.x && point.x <= max.x &&
        point.y >= min.y && point.y <= max.y &&
        point.z >= min.z && point.z <= max.z
    }
}

public struct OrbitCameraConfig {
    /// Pitch limits in radians (safe margin away from +-pi/2 to prevent gimbal flip).
    public var minPitchRad: Float = -65.0 * .pi / 180.0
    public var maxPitchRad: Float = 75.0 * .pi / 180.0
    public var targetBoomLength: Float = 6.0
    public var minBoomLength: Float = 0.6
    /// Spherecast probe radius keeping the camera near plane clear of walls.
    public var probeRadius: Float = 0.28
    /// Extra safety margin subtracted from hit distance on pull-in.
    public var wallPullMargin: Float = 0.04
    /// Half-life (seconds) for smooth boom pop-out recovery after clearing an obstacle.
    public var boomRecoverHalfLife: Float = 0.25
    /// Half-life (seconds) for damped pivot follow.
    public var followHalfLife: Float = 0.12
    /// Maximum velocity look-ahead shift in world meters.
    public var lookAheadDistance: Float = 1.5
    /// Target speed that saturates full look-ahead distance.
    public var lookAheadSpeedRef: Float = 6.0
    /// Half-life (seconds) for look-ahead smoothing.
    public var lookAheadHalfLife: Float = 0.20
    /// Vertical pivot offset above target feet (e.g. shoulder/head height).
    public var pivotOffset: SIMD3<Float> = SIMD3(0, 1.5, 0)

    public init() {}
}

public struct CameraBasis: Equatable {
    public let position: SIMD3<Float>
    public let right: SIMD3<Float>
    public let up: SIMD3<Float>
    public let forward: SIMD3<Float>
    /// Right-handed view matrix mapping world points into camera space (-Z forward).
    public let viewMatrix: simd_float4x4
}

/// Frame-rate-independent exponential smoothing factor from half-life h (seconds).
/// Returns 1 - 0.5^(dt / h), guaranteeing identical decay at 30 Hz, 60 Hz, or 240 Hz.
public func halfLifeAlpha(dt: Float, halfLife: Float) -> Float {
    if halfLife <= 1e-6 { return 1.0 }
    if dt <= 0 { return 0.0 }
    return 1.0 - pow(0.5, dt / halfLife)
}

/// Wrap angle cleanly into [-pi, pi) so yaw never loses floating-point precision after many spins.
public func wrapAnglePi(_ angle: Float) -> Float {
    let twoPi = 2.0 * Float.pi
    var wrapped = fmod(angle + Float.pi, twoPi)
    if wrapped < 0 { wrapped += twoPi }
    return wrapped - Float.pi
}

/// Conservative spherecast (raycast against Minkowski-expanded AABB [min - r, max + r]).
/// Guarantees that placing the camera at `origin + dir * hitDist` keeps distance to `box` >= `radius`.
public func sphereCastAABB(
    origin: SIMD3<Float>,
    dir: SIMD3<Float>,
    maxDistance: Float,
    radius: Float,
    box: AABB3D
) -> Float? {
    let rVec = SIMD3<Float>(repeating: max(0, radius))
    let bMin = box.min - rVec
    let bMax = box.max + rVec

    var tMin: Float = 0.0
    var tMax: Float = maxDistance

    for k in 0..<3 {
        if abs(dir[k]) < 1e-7 {
            if origin[k] < bMin[k] || origin[k] > bMax[k] {
                return nil
            }
        } else {
            let invD = 1.0 / dir[k]
            var t1 = (bMin[k] - origin[k]) * invD
            var t2 = (bMax[k] - origin[k]) * invD
            if t1 > t2 { swap(&t1, &t2) }
            tMin = max(tMin, t1)
            tMax = min(tMax, t2)
            if tMin > tMax { return nil }
        }
    }

    if tMin < 0 || tMin > maxDistance { return nil }
    return tMin
}

public struct OrbitCamera3D {
    public var yaw: Float
    public var pitch: Float
    public var smoothedBasePivot: SIMD3<Float>
    public var lookAheadOffset: SIMD3<Float> = .zero
    public var currentBoomLength: Float
    public var position: SIMD3<Float>
    public var config: OrbitCameraConfig

    /// Effective look-at pivot combining damped target position and smoothed velocity look-ahead.
    public var smoothedPivot: SIMD3<Float> { smoothedBasePivot + lookAheadOffset }

    public init(
        targetPos: SIMD3<Float>,
        yaw: Float = 0.0,
        pitch: Float = 18.0 * .pi / 180.0,
        config: OrbitCameraConfig = OrbitCameraConfig()
    ) {
        self.config = config
        self.yaw = wrapAnglePi(yaw)
        self.pitch = max(config.minPitchRad, min(config.maxPitchRad, pitch))
        self.smoothedBasePivot = targetPos + config.pivotOffset
        self.currentBoomLength = config.targetBoomLength
        let dir = Self.boomDirection(yaw: self.yaw, pitch: self.pitch)
        self.position = self.smoothedBasePivot + dir * self.currentBoomLength
    }

    public mutating func applyLookInput(deltaYaw: Float, deltaPitch: Float) {
        yaw = wrapAnglePi(yaw + deltaYaw)
        pitch = max(config.minPitchRad, min(config.maxPitchRad, pitch + deltaPitch))
    }

    /// Unit vector pointing from the pivot outward to the camera.
    public static func boomDirection(yaw: Float, pitch: Float) -> SIMD3<Float> {
        let cp = cos(pitch)
        return SIMD3<Float>(
            cp * sin(yaw),
            sin(pitch),
            cp * cos(yaw)
        )
    }

    public mutating func update(
        targetPos: SIMD3<Float>,
        targetVel: SIMD3<Float>,
        dt: Float,
        obstacles: [AABB3D]
    ) -> CameraBasis {
        // 1. Velocity look-ahead (horizontal XZ + damped).
        let horizVel = SIMD3<Float>(targetVel.x, 0, targetVel.z)
        let speed = simd_length(horizVel)
        let wantLookAhead: SIMD3<Float>
        if speed > 1e-5 {
            let frac = min(1.0, speed / max(1e-4, config.lookAheadSpeedRef))
            wantLookAhead = (horizVel / speed) * (frac * config.lookAheadDistance)
        } else {
            wantLookAhead = .zero
        }
        let laAlpha = halfLifeAlpha(dt: dt, halfLife: config.lookAheadHalfLife)
        lookAheadOffset += (wantLookAhead - lookAheadOffset) * laAlpha

        // 2. Damped target follow decoupled from look-ahead so both filters stay exact across frame rates.
        let desiredBase = targetPos + config.pivotOffset
        let followAlpha = halfLifeAlpha(dt: dt, halfLife: config.followHalfLife)
        smoothedBasePivot += (desiredBase - smoothedBasePivot) * followAlpha
        let pivot = smoothedPivot

        // 3. Spring-arm spherecast against all obstacle AABBs.
        let dir = Self.boomDirection(yaw: yaw, pitch: pitch)
        var closestHit = config.targetBoomLength
        for box in obstacles {
            if let hitDist = sphereCastAABB(
                origin: pivot,
                dir: dir,
                maxDistance: config.targetBoomLength,
                radius: config.probeRadius,
                box: box
            ) {
                let pulled = max(config.minBoomLength, hitDist - config.wallPullMargin)
                if pulled < closestHit {
                    closestHit = pulled
                }
            }
        }

        // 4. Instant pull-in when occluded; smooth exponential half-life pop-out when clear.
        if closestHit < currentBoomLength {
            currentBoomLength = closestHit
        } else {
            let popAlpha = halfLifeAlpha(dt: dt, halfLife: config.boomRecoverHalfLife)
            currentBoomLength += (closestHit - currentBoomLength) * popAlpha
        }

        // 5. Compute final camera world position and roll-free lookAt basis.
        position = pivot + dir * currentBoomLength
        return Self.buildLookAtBasis(eye: position, target: pivot)
    }

    /// Build a strictly roll-free right-handed orthonormal lookAt basis and view matrix.
    public static func buildLookAtBasis(
        eye: SIMD3<Float>,
        target: SIMD3<Float>,
        worldUp: SIMD3<Float> = SIMD3(0, 1, 0)
    ) -> CameraBasis {
        let forward = simd_normalize(target - eye)
        let right = simd_normalize(simd_cross(forward, worldUp))
        let up = simd_cross(right, forward)

        // Right-handed view matrix with -Z along forward.
        let col0 = SIMD4<Float>(right.x, up.x, -forward.x, 0)
        let col1 = SIMD4<Float>(right.y, up.y, -forward.y, 0)
        let col2 = SIMD4<Float>(right.z, up.z, -forward.z, 0)
        let col3 = SIMD4<Float>(
            -simd_dot(right, eye),
            -simd_dot(up, eye),
            simd_dot(forward, eye),
            1
        )
        let view = simd_float4x4(columns: (col0, col1, col2, col3))
        return CameraBasis(position: eye, right: right, up: up, forward: forward, viewMatrix: view)
    }
}
