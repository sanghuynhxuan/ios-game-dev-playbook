import Foundation
import simd

public struct AimTarget: Equatable {
    public var id: Int
    public var position: SIMD3<Double>

    public init(id: Int, position: SIMD3<Double>) {
        self.id = id
        self.position = position
    }
}

public struct AimAssistConfig: Equatable {
    /// Master intensity slider: 0.0 disables all assist, 1.0 applies full tuning.
    public var intensity: Double
    /// Outer half-angle (degrees) where reticle slowdown begins.
    public var slowdownConeDeg: Double
    /// Middle half-angle (degrees) where soft rotational pull engages while aiming.
    public var pullConeDeg: Double
    /// Inner half-angle (degrees) where fired shots magnetize onto target center.
    public var bulletConeDeg: Double
    /// Friction multiplier at the center of the slowdown cone (1.0 = no slowdown).
    public var minSlowdownMultiplier: Double
    /// Maximum rotational pull rate in degrees per second at full intensity.
    public var maxPullDegreesPerSec: Double
    /// Distances below minRange receive zero assist (prevents point-blank camera spin).
    public var minRange: Double
    /// Distance where close falloff reaches full assist.
    public var optimalMinRange: Double
    /// Distance where far falloff begins.
    public var optimalMaxRange: Double
    /// Distances above maxRange receive zero assist.
    public var maxRange: Double
    /// Angular score advantage (degrees) granted to the currently locked target to stop flicker.
    public var switchHysteresisDeg: Double
    /// Minimum player look input length required before rotational pull engages.
    public var activeInputThreshold: Double

    public init(
        intensity: Double = 1.0,
        slowdownConeDeg: Double = 12.0,
        pullConeDeg: Double = 8.0,
        bulletConeDeg: Double = 3.0,
        minSlowdownMultiplier: Double = 0.42,
        maxPullDegreesPerSec: Double = 45.0,
        minRange: Double = 2.0,
        optimalMinRange: Double = 5.0,
        optimalMaxRange: Double = 35.0,
        maxRange: Double = 55.0,
        switchHysteresisDeg: Double = 2.5,
        activeInputThreshold: Double = 0.05
    ) {
        self.intensity = min(max(intensity, 0.0), 1.0)
        self.slowdownConeDeg = max(0.5, slowdownConeDeg)
        self.pullConeDeg = min(max(0.1, pullConeDeg), self.slowdownConeDeg)
        self.bulletConeDeg = min(max(0.1, bulletConeDeg), self.pullConeDeg)
        self.minSlowdownMultiplier = min(max(minSlowdownMultiplier, 0.1), 1.0)
        self.maxPullDegreesPerSec = max(0.0, maxPullDegreesPerSec)
        self.minRange = max(0.0, minRange)
        self.optimalMinRange = max(self.minRange + 0.1, optimalMinRange)
        self.optimalMaxRange = max(self.optimalMinRange + 0.1, optimalMaxRange)
        self.maxRange = max(self.optimalMaxRange + 0.1, maxRange)
        self.switchHysteresisDeg = max(0.0, switchHysteresisDeg)
        self.activeInputThreshold = max(0.0, activeInputThreshold)
    }
}

public struct AimAssistResult: Equatable {
    public var adjustedLookDelta: SIMD2<Double>
    public var rotationalPullDeltaDeg: SIMD2<Double>
    public var slowdownMultiplier: Double
    public var pullStrengthNormalized: Double
    public var distanceWeight: Double
    public var lockedTargetID: Int?
    public var targetAngleDeg: Double?
    public var bulletDirection: SIMD3<Double>
    public var bulletMagnetized: Bool
}

public final class AimAssistController {
    public var config: AimAssistConfig
    public private(set) var lockedTargetID: Int?

    public init(config: AimAssistConfig = AimAssistConfig()) {
        self.config = config
    }

    public func resetLock() {
        lockedTargetID = nil
    }

    /// Smooth Hermite interpolation on [0, 1].
    public static func smoothstep(_ x: Double) -> Double {
        let t = min(max(x, 0.0), 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    /// Distance weight: 0 below minRange or above maxRange, 1 across [optimalMinRange, optimalMaxRange].
    public func distanceWeight(for distance: Double) -> Double {
        if distance <= config.minRange || distance >= config.maxRange {
            return 0.0
        }
        if distance < config.optimalMinRange {
            let t = (distance - config.minRange) / (config.optimalMinRange - config.minRange)
            return Self.smoothstep(t)
        }
        if distance > config.optimalMaxRange {
            let t = (config.maxRange - distance) / (config.maxRange - config.optimalMaxRange)
            return Self.smoothstep(t)
        }
        return 1.0
    }

    /// Angular slowdown multiplier at given off-axis angle, assuming full distance weight.
    public func slowdownCurve(angleDeg: Double, distWeight: Double = 1.0) -> Double {
        let k = config.intensity * distWeight
        if k <= 0.0 || angleDeg >= config.slowdownConeDeg {
            return 1.0
        }
        let u = 1.0 - max(0.0, angleDeg) / config.slowdownConeDeg
        let weight = Self.smoothstep(u) * k
        return 1.0 - (1.0 - config.minSlowdownMultiplier) * weight
    }

    /// Normalized rotational pull strength [0, 1] at given off-axis angle.
    public func pullCurve(angleDeg: Double, distWeight: Double = 1.0) -> Double {
        let k = config.intensity * distWeight
        if k <= 0.0 || angleDeg >= config.pullConeDeg {
            return 0.0
        }
        let u = 1.0 - max(0.0, angleDeg) / config.pullConeDeg
        return Self.smoothstep(u) * k
    }

    /// Evaluates aim slowdown, active-only rotational pull, target lock hysteresis, and bullet magnetism.
    /// Coordinate convention: +X right, +Y up, +Z forward.
    public func evaluate(
        origin: SIMD3<Double>,
        aimForward: SIMD3<Double>,
        lookInput: SIMD2<Double>,
        dt: Double,
        targets: [AimTarget]
    ) -> AimAssistResult {
        let forwardLen = simd_length(aimForward)
        let forward = forwardLen > 1e-9 ? aimForward / forwardLen : SIMD3<Double>(0, 0, 1)

        if config.intensity <= 0.0 || targets.isEmpty {
            lockedTargetID = nil
            return AimAssistResult(
                adjustedLookDelta: lookInput,
                rotationalPullDeltaDeg: .zero,
                slowdownMultiplier: 1.0,
                pullStrengthNormalized: 0.0,
                distanceWeight: 0.0,
                lockedTargetID: nil,
                targetAngleDeg: nil,
                bulletDirection: forward,
                bulletMagnetized: false
            )
        }

        // Build right-handed camera basis (+X right, +Y up, +Z forward).
        let worldUp = abs(forward.y) > 0.99 ? SIMD3<Double>(0, 0, -1) : SIMD3<Double>(0, 1, 0)
        let right = simd_normalize(simd_cross(worldUp, forward))
        let up = simd_normalize(simd_cross(forward, right))

        struct Candidate {
            let target: AimTarget
            let toTarget: SIMD3<Double>
            let distance: Double
            let distWeight: Double
            let angleDeg: Double
            let scoreDeg: Double
        }

        var best: Candidate?
        for target in targets {
            let delta = target.position - origin
            let dist = simd_length(delta)
            guard dist > 1e-6 else { continue }
            let dWeight = distanceWeight(for: dist)
            guard dWeight > 0.0 else { continue }

            let dir = delta / dist
            let cosAng = min(max(simd_dot(forward, dir), -1.0), 1.0)
            let angleDeg = acos(cosAng) * 180.0 / Double.pi
            guard angleDeg <= config.slowdownConeDeg else { continue }

            let hysteresisBonus = (target.id == lockedTargetID) ? config.switchHysteresisDeg : 0.0
            let score = angleDeg - hysteresisBonus
            let cand = Candidate(
                target: target,
                toTarget: dir,
                distance: dist,
                distWeight: dWeight,
                angleDeg: angleDeg,
                scoreDeg: score
            )

            if let cur = best {
                if cand.scoreDeg < cur.scoreDeg - 1e-9 ||
                    (abs(cand.scoreDeg - cur.scoreDeg) <= 1e-9 && cand.target.id < cur.target.id) {
                    best = cand
                }
            } else {
                best = cand
            }
        }

        guard let chosen = best else {
            lockedTargetID = nil
            return AimAssistResult(
                adjustedLookDelta: lookInput,
                rotationalPullDeltaDeg: .zero,
                slowdownMultiplier: 1.0,
                pullStrengthNormalized: 0.0,
                distanceWeight: 0.0,
                lockedTargetID: nil,
                targetAngleDeg: nil,
                bulletDirection: forward,
                bulletMagnetized: false
            )
        }

        lockedTargetID = chosen.target.id

        // (a) Reticle slowdown
        let slowdown = slowdownCurve(angleDeg: chosen.angleDeg, distWeight: chosen.distWeight)
        let adjustedLook = lookInput * slowdown

        // (b) Rotational pull only while player is actively aiming
        let pullStrength = pullCurve(angleDeg: chosen.angleDeg, distWeight: chosen.distWeight)
        let playerInputMag = simd_length(lookInput)
        var pullDeltaDeg = SIMD2<Double>.zero

        if playerInputMag >= config.activeInputThreshold && pullStrength > 0.0 && dt > 0.0 {
            let localX = simd_dot(chosen.toTarget, right)
            let localY = simd_dot(chosen.toTarget, up)
            let localZ = max(1e-6, simd_dot(chosen.toTarget, forward))

            let yawErrDeg = atan2(localX, localZ) * 180.0 / Double.pi
            let pitchErrDeg = atan2(localY, hypot(localX, localZ)) * 180.0 / Double.pi
            let errVec = SIMD2<Double>(yawErrDeg, pitchErrDeg)
            let errLen = simd_length(errVec)

            if errLen > 1e-6 {
                let maxStep = config.maxPullDegreesPerSec * dt * pullStrength
                let clampedStep = min(maxStep, errLen)
                pullDeltaDeg = (errVec / errLen) * clampedStep
            }
        }

        // (c) Bullet magnetism inside tight inner cone
        let effectiveBulletCone = config.bulletConeDeg * config.intensity
        let bulletMagnetized = (chosen.angleDeg <= effectiveBulletCone) && (chosen.distWeight > 0.0)
        let bulletDir = bulletMagnetized ? chosen.toTarget : forward

        return AimAssistResult(
            adjustedLookDelta: adjustedLook,
            rotationalPullDeltaDeg: pullDeltaDeg,
            slowdownMultiplier: slowdown,
            pullStrengthNormalized: pullStrength,
            distanceWeight: chosen.distWeight,
            lockedTargetID: chosen.target.id,
            targetAngleDeg: chosen.angleDeg,
            bulletDirection: bulletDir,
            bulletMagnetized: bulletMagnetized
        )
    }
}
