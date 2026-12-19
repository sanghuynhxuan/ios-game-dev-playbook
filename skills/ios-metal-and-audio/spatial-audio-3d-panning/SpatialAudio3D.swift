import Foundation
import simd

public enum DistanceRolloffModel: Equatable {
    case inverseClamped
    case linear
    case exponential
}

public struct AudioListener: Equatable {
    public var position: SIMD3<Float>
    public var forward: SIMD3<Float>
    public var up: SIMD3<Float>
    public var velocity: SIMD3<Float>

    public init(
        position: SIMD3<Float> = SIMD3<Float>(0, 0, 0),
        forward: SIMD3<Float> = SIMD3<Float>(0, 0, -1),
        up: SIMD3<Float> = SIMD3<Float>(0, 1, 0),
        velocity: SIMD3<Float> = SIMD3<Float>(0, 0, 0)
    ) {
        self.position = position
        self.forward = forward
        self.up = up
        self.velocity = velocity
    }

    /// Computes a right-handed orthonormal listener basis `(right, trueUp, fwd)`.
    public func basis() -> (right: SIMD3<Float>, trueUp: SIMD3<Float>, fwd: SIMD3<Float>) {
        let fLen = simd_length(forward)
        let fwd = fLen > 1e-6 ? (forward / fLen) : SIMD3<Float>(0, 0, -1)
        let uLen = simd_length(up)
        let upNorm = uLen > 1e-6 ? (up / uLen) : SIMD3<Float>(0, 1, 0)

        var r = simd_cross(fwd, upNorm)
        let rLen = simd_length(r)
        if rLen <= 1e-6 {
            // Fallback if forward is parallel to up
            let fallbackUp: SIMD3<Float> = abs(fwd.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
            r = simd_cross(fwd, fallbackUp)
        }
        let right = simd_normalize(r)
        let trueUp = simd_cross(right, fwd)
        return (right, trueUp, fwd)
    }

    /// Transforms a world-space point into listener-local space:
    /// `+X = right ear`, `+Y = up`, `+Z = forward ahead`.
    public func toLocal(_ worldPos: SIMD3<Float>) -> SIMD3<Float> {
        let delta = worldPos - position
        let (right, trueUp, fwd) = basis()
        return SIMD3<Float>(
            simd_dot(delta, right),
            simd_dot(delta, trueUp),
            simd_dot(delta, fwd)
        )
    }
}

public struct SoundCone: Equatable {
    /// World-space emission direction (normalized internally).
    public var direction: SIMD3<Float>
    /// Full inner cone angle in degrees (gain == 1.0 inside).
    public var innerAngleDeg: Float
    /// Full outer cone angle in degrees (gain == outerGain outside).
    public var outerAngleDeg: Float
    /// Gain outside outer cone in [0, 1].
    public var outerGain: Float

    public init(
        direction: SIMD3<Float> = SIMD3<Float>(0, 0, -1),
        innerAngleDeg: Float = 60.0,
        outerAngleDeg: Float = 140.0,
        outerGain: Float = 0.2
    ) {
        self.direction = direction
        self.innerAngleDeg = max(0.0, min(innerAngleDeg, 360.0))
        self.outerAngleDeg = max(self.innerAngleDeg, min(outerAngleDeg, 360.0))
        self.outerGain = max(0.0, min(outerGain, 1.0))
    }
}

public struct SpatialAudioSource: Equatable {
    public let id: String
    public var position: SIMD3<Float>
    public var velocity: SIMD3<Float>
    public var baseGain: Float
    public var priority: Int
    public var rolloffModel: DistanceRolloffModel
    public var refDistance: Float
    public var maxDistance: Float
    public var rolloffFactor: Float
    public var monoSpreadRadius: Float
    public var cone: SoundCone?

    public init(
        id: String,
        position: SIMD3<Float>,
        velocity: SIMD3<Float> = SIMD3<Float>(0, 0, 0),
        baseGain: Float = 1.0,
        priority: Int = 0,
        rolloffModel: DistanceRolloffModel = .inverseClamped,
        refDistance: Float = 2.0,
        maxDistance: Float = 30.0,
        rolloffFactor: Float = 1.0,
        monoSpreadRadius: Float = 0.0,
        cone: SoundCone? = nil
    ) {
        self.id = id
        self.position = position
        self.velocity = velocity
        self.baseGain = max(0.0, baseGain)
        self.priority = priority
        self.rolloffModel = rolloffModel
        self.refDistance = max(refDistance, 1e-4)
        self.maxDistance = max(maxDistance, self.refDistance + 1e-4)
        self.rolloffFactor = max(rolloffFactor, 0.0)
        self.monoSpreadRadius = max(monoSpreadRadius, 0.0)
        self.cone = cone
    }
}

public struct SpatialEvalResult: Equatable {
    public let sourceID: String
    public let distance: Float
    public let azimuthRad: Float
    public let pan: Float
    public let distanceGain: Float
    public let coneGain: Float
    public let effectiveGain: Float
    public let panLeft: Float
    public let panRight: Float
    public let leftGain: Float
    public let rightGain: Float
    public let dopplerPitch: Float
    public let priority: Int
}

public struct SpatialAudioEngine {
    public var speedOfSound: Float
    public var dopplerFactor: Float
    public var minDopplerPitch: Float
    public var maxDopplerPitch: Float

    public init(
        speedOfSound: Float = 343.0,
        dopplerFactor: Float = 1.0,
        minDopplerPitch: Float = 0.5,
        maxDopplerPitch: Float = 2.0
    ) {
        self.speedOfSound = max(speedOfSound, 1.0)
        self.dopplerFactor = max(dopplerFactor, 0.0)
        self.minDopplerPitch = max(minDopplerPitch, 0.05)
        self.maxDopplerPitch = max(maxDopplerPitch, self.minDopplerPitch)
    }

    /// Evaluates distance attenuation for inverse-clamped, linear, or exponential models.
    public func distanceAttenuation(
        distance: Float,
        model: DistanceRolloffModel,
        refDistance: Float,
        maxDistance: Float,
        rolloffFactor: Float = 1.0
    ) -> Float {
        let refD = max(refDistance, 1e-4)
        let maxD = max(maxDistance, refD + 1e-4)
        let d = min(max(distance, refD), maxD)

        switch model {
        case .inverseClamped:
            let denom = refD + rolloffFactor * (d - refD)
            return denom > 1e-6 ? min(max(refD / denom, 0.0), 1.0) : 1.0
        case .linear:
            let g = 1.0 - rolloffFactor * (d - refD) / (maxD - refD)
            return min(max(g, 0.0), 1.0)
        case .exponential:
            let ratio = d / refD
            let g = pow(ratio, -rolloffFactor)
            return min(max(g, 0.0), 1.0)
        }
    }

    /// Constant-power stereo panner: maps `pan` in `[-1, 1]` to `theta = (pan + 1) * pi / 4`,
    /// returning `(cos(theta), sin(theta))` so `left^2 + right^2 == 1.0`.
    public func constantPowerPan(_ pan: Float) -> (left: Float, right: Float) {
        let p = min(max(pan, -1.0), 1.0)
        let theta = (p + 1.0) * (Float.pi * 0.25)
        return (cos(theta), sin(theta))
    }

    /// Computes directional sound-cone attenuation for a listener position relative to a source.
    public func coneAttenuation(
        sourcePosition: SIMD3<Float>,
        listenerPosition: SIMD3<Float>,
        cone: SoundCone
    ) -> Float {
        let toListener = listenerPosition - sourcePosition
        let dist = simd_length(toListener)
        if dist <= 1e-6 { return 1.0 }

        let dirLen = simd_length(cone.direction)
        if dirLen <= 1e-6 { return 1.0 }

        let dirNorm = cone.direction / dirLen
        let toLNorm = toListener / dist
        let cosAngle = min(max(simd_dot(dirNorm, toLNorm), -1.0), 1.0)
        let angleDeg = acos(cosAngle) * (180.0 / Float.pi)

        let innerHalf = cone.innerAngleDeg * 0.5
        let outerHalf = cone.outerAngleDeg * 0.5

        if angleDeg <= innerHalf { return 1.0 }
        if angleDeg >= outerHalf { return cone.outerGain }
        let span = max(outerHalf - innerHalf, 1e-5)
        let u = (angleDeg - innerHalf) / span
        return 1.0 + (cone.outerGain - 1.0) * u
    }

    /// Computes clamped Doppler pitch ratio `(c + vL) / (c + vS)` where `vL` and `vS` are
    /// radial velocity projections along `normalize(source - listener)`.
    /// Safely guards Mach-1 divide-by-zero and clamps result to `[minDopplerPitch, maxDopplerPitch]`.
    public func dopplerPitch(
        listenerPosition: SIMD3<Float>,
        listenerVelocity: SIMD3<Float>,
        sourcePosition: SIMD3<Float>,
        sourceVelocity: SIMD3<Float>
    ) -> Float {
        let delta = sourcePosition - listenerPosition
        let dist = simd_length(delta)
        if dist <= 1e-6 || dopplerFactor <= 0.0 {
            return 1.0
        }

        let dir = delta / dist
        // vL > 0 when listener approaches source; vS < 0 when source approaches listener.
        let vL = simd_dot(listenerVelocity, dir) * dopplerFactor
        let vS = simd_dot(sourceVelocity, dir) * dopplerFactor

        let numer = speedOfSound + vL
        let denom = speedOfSound + vS

        if numer <= 0.0 {
            return minDopplerPitch
        }
        if denom <= 1e-4 {
            return maxDopplerPitch
        }

        let raw = numer / denom
        if !raw.isFinite {
            return maxDopplerPitch
        }
        return min(max(raw, minDopplerPitch), maxDopplerPitch)
    }

    /// Full spatial evaluation for one sound source against a listener.
    public func evaluate(source: SpatialAudioSource, listener: AudioListener) -> SpatialEvalResult {
        let local = listener.toLocal(source.position)
        let dist = simd_length(local)

        let horizLen = hypot(local.x, local.z)
        let azimuthRad: Float = horizLen > 1e-6 ? atan2(local.x, local.z) : 0.0
        var pan: Float = horizLen > 1e-6 ? (local.x / horizLen) : 0.0

        // Optional near-field mono spread smoothly narrows hard pan when very close to the head.
        if source.monoSpreadRadius > 1e-6 && dist < source.monoSpreadRadius {
            let spreadScale = max(0.0, min(dist / source.monoSpreadRadius, 1.0))
            pan *= spreadScale
        }

        let (panL, panR) = constantPowerPan(pan)
        let distGain = distanceAttenuation(
            distance: dist,
            model: source.rolloffModel,
            refDistance: source.refDistance,
            maxDistance: source.maxDistance,
            rolloffFactor: source.rolloffFactor
        )
        let coneGain: Float
        if let cone = source.cone {
            coneGain = coneAttenuation(sourcePosition: source.position, listenerPosition: listener.position, cone: cone)
        } else {
            coneGain = 1.0
        }

        let effGain = source.baseGain * distGain * coneGain
        let pitch = dopplerPitch(
            listenerPosition: listener.position,
            listenerVelocity: listener.velocity,
            sourcePosition: source.position,
            sourceVelocity: source.velocity
        )

        return SpatialEvalResult(
            sourceID: source.id,
            distance: dist,
            azimuthRad: azimuthRad,
            pan: pan,
            distanceGain: distGain,
            coneGain: coneGain,
            effectiveGain: effGain,
            panLeft: panL,
            panRight: panR,
            leftGain: effGain * panL,
            rightGain: effGain * panR,
            dopplerPitch: pitch,
            priority: source.priority
        )
    }

    /// Selects the top `maxVoices` audible voices sorted by `(priority DESC, effectiveGain DESC, id ASC)`.
    /// Voices below `audibleThreshold` are dropped cleanly to stay inside mobile CPU voice budgets.
    public func cullVoices(
        sources: [SpatialAudioSource],
        listener: AudioListener,
        maxVoices: Int,
        audibleThreshold: Float = 0.005
    ) -> [SpatialEvalResult] {
        guard maxVoices > 0 else { return [] }
        let audible = sources
            .map { evaluate(source: $0, listener: listener) }
            .filter { $0.effectiveGain >= audibleThreshold }
            .sorted { a, b in
                if a.priority != b.priority { return a.priority > b.priority }
                if abs(a.effectiveGain - b.effectiveGain) > 1e-6 { return a.effectiveGain > b.effectiveGain }
                return a.sourceID < b.sourceID
            }
        return Array(audible.prefix(maxVoices))
    }
}

/// Deterministic SplitMix64 PRNG for randomized 3D determinism verification.
public struct SplitMix64 {
    private var state: UInt64
    public init(seed: UInt64) { self.state = seed }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func nextFloat(in range: ClosedRange<Float>) -> Float {
        let u = Float(nextUInt64() >> 40) / Float(1 << 24)
        return range.lowerBound + u * (range.upperBound - range.lowerBound)
    }

    public mutating func nextInt(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(nextUInt64() % span)
    }
}
