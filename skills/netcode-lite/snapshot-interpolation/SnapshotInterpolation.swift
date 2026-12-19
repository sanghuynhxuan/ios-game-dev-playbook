import Foundation
import simd

// MARK: - Seeded RNG (SplitMix64)

public struct SplitMix64 {
    public private(set) var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func nextUnitDouble() -> Double {
        Double(nextUInt64() >> 11) * (1.0 / Double(1 << 53))
    }

    public mutating func nextRange(_ lo: Double, _ hi: Double) -> Double {
        lo + (hi - lo) * nextUnitDouble()
    }
}

// MARK: - Shortest-Arc Angle Math

public func wrapAnglePi(_ angle: Double) -> Double {
    var a = angle.truncatingRemainder(dividingBy: 2.0 * .pi)
    if a > .pi { a -= 2.0 * .pi }
    if a <= -.pi { a += 2.0 * .pi }
    return a
}

public func shortestAngleDelta(from a: Double, to b: Double) -> Double {
    wrapAnglePi(b - a)
}

public func lerpAngle(from a: Double, to b: Double, t: Double) -> Double {
    wrapAnglePi(a + shortestAngleDelta(from: a, to: b) * t)
}

// MARK: - Snapshot Types & Configuration

public struct EntitySnapshot: Equatable {
    public var serverTime: Double
    public var pos: SIMD2<Double>
    public var vel: SIMD2<Double>
    public var yaw: Double

    public init(serverTime: Double, pos: SIMD2<Double>, vel: SIMD2<Double>, yaw: Double) {
        self.serverTime = serverTime
        self.pos = pos
        self.vel = vel
        self.yaw = wrapAnglePi(yaw)
    }
}

public enum InterpMode: String {
    case linear
    case cubicHermite
}

public enum SampleStatus: Equatable {
    case empty
    case exact
    case interpolated
    case extrapolated
    case clamped
}

public struct SampledState: Equatable {
    public var pos: SIMD2<Double>
    public var vel: SIMD2<Double>
    public var yaw: Double
    public var status: SampleStatus
    public var extrapDuration: Double
}

public struct SnapshotInterpConfig {
    public var serverTickInterval: Double
    public var interpDelay: Double
    public var maxExtrapSec: Double
    public var maxBufferCount: Int
    public var maxClockSkewRatio: Double
    public var clockFilterAlpha: Double
    public var clockSnapThreshold: Double
    public var recoverySmoothRate: Double
    public var hardSnapDistance: Double

    public static let `default` = SnapshotInterpConfig(
        serverTickInterval: 0.05,   // 20 Hz server snapshots
        interpDelay: 0.10,          // 2 * tickInterval
        maxExtrapSec: 0.20,         // bounded dead-reckoning cap
        maxBufferCount: 32,
        maxClockSkewRatio: 0.05,    // max +/-5% smooth clock rate adjustment
        clockFilterAlpha: 0.15,
        clockSnapThreshold: 0.25,
        recoverySmoothRate: 12.0,
        hardSnapDistance: 12.0
    )
}

// MARK: - Sorted Snapshot Ring Buffer

public struct SnapshotBuffer {
    public let maxCount: Int
    private var storage: [EntitySnapshot] = []

    public init(maxCount: Int = 32) {
        self.maxCount = max(2, maxCount)
        self.storage.reserveCapacity(self.maxCount)
    }

    public var count: Int { storage.count }
    public var snapshots: [EntitySnapshot] { storage }
    public var oldest: EntitySnapshot? { storage.first }
    public var newest: EntitySnapshot? { storage.last }

    /// Inserts snapshot in ascending serverTime order. Ignores duplicate timestamps.
    @discardableResult
    public mutating func push(_ snap: EntitySnapshot) -> Bool {
        var lo = 0
        var hi = storage.count
        while lo < hi {
            let mid = lo + ((hi - lo) >> 1)
            if storage[mid].serverTime < snap.serverTime {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        // Reject duplicates within 1 ns tolerance
        if lo < storage.count && abs(storage[lo].serverTime - snap.serverTime) < 1e-9 {
            return false
        }
        if lo > 0 && abs(storage[lo - 1].serverTime - snap.serverTime) < 1e-9 {
            return false
        }

        storage.insert(snap, at: lo)
        if storage.count > maxCount {
            storage.removeFirst(storage.count - maxCount)
        }
        return true
    }

    public func sample(
        at renderTime: Double,
        mode: InterpMode = .cubicHermite,
        maxExtrapSec: Double = 0.20
    ) -> SampledState {
        guard let first = storage.first, let last = storage.last else {
            return SampledState(pos: .zero, vel: .zero, yaw: 0, status: .empty, extrapDuration: 0)
        }

        // Before or equal to oldest snapshot
        if renderTime <= first.serverTime + 1e-9 {
            let isExact = abs(renderTime - first.serverTime) <= 1e-9
            return SampledState(
                pos: first.pos,
                vel: first.vel,
                yaw: first.yaw,
                status: isExact ? .exact : .clamped,
                extrapDuration: 0
            )
        }

        // Past newest snapshot -> bounded dead-reckoning extrapolation
        if renderTime >= last.serverTime - 1e-9 {
            let extrapDt = renderTime - last.serverTime
            if abs(extrapDt) <= 1e-9 {
                return SampledState(pos: last.pos, vel: last.vel, yaw: last.yaw, status: .exact, extrapDuration: 0)
            }
            if extrapDt <= maxExtrapSec {
                return SampledState(
                    pos: last.pos + last.vel * extrapDt,
                    vel: last.vel,
                    yaw: last.yaw,
                    status: .extrapolated,
                    extrapDuration: extrapDt
                )
            } else {
                return SampledState(
                    pos: last.pos + last.vel * maxExtrapSec,
                    vel: .zero,
                    yaw: last.yaw,
                    status: .clamped,
                    extrapDuration: maxExtrapSec
                )
            }
        }

        // Binary search for bracketing snapshots s0.serverTime <= renderTime <= s1.serverTime
        var lo = 0
        var hi = storage.count - 1
        while lo + 1 < hi {
            let mid = lo + ((hi - lo) >> 1)
            if storage[mid].serverTime <= renderTime {
                lo = mid
            } else {
                hi = mid
            }
        }

        let s0 = storage[lo]
        let s1 = storage[hi]
        if abs(renderTime - s0.serverTime) <= 1e-9 {
            return SampledState(pos: s0.pos, vel: s0.vel, yaw: s0.yaw, status: .exact, extrapDuration: 0)
        }
        if abs(renderTime - s1.serverTime) <= 1e-9 {
            return SampledState(pos: s1.pos, vel: s1.vel, yaw: s1.yaw, status: .exact, extrapDuration: 0)
        }

        let dt = s1.serverTime - s0.serverTime
        let u = (renderTime - s0.serverTime) / dt
        let yaw = lerpAngle(from: s0.yaw, to: s1.yaw, t: u)

        switch mode {
        case .linear:
            let pos = s0.pos + (s1.pos - s0.pos) * u
            let vel = s0.vel + (s1.vel - s0.vel) * u
            return SampledState(pos: pos, vel: vel, yaw: yaw, status: .interpolated, extrapDuration: 0)

        case .cubicHermite:
            let u2 = u * u
            let u3 = u2 * u
            let h00 = 2.0 * u3 - 3.0 * u2 + 1.0
            let h10 = u3 - 2.0 * u2 + u
            let h01 = -2.0 * u3 + 3.0 * u2
            let h11 = u3 - u2

            let m0 = s0.vel * dt
            let m1 = s1.vel * dt
            let pos = s0.pos * h00 + m0 * h10 + s1.pos * h01 + m1 * h11

            let dh00 = 6.0 * u2 - 6.0 * u
            let dh10 = 3.0 * u2 - 4.0 * u + 1.0
            let dh01 = -6.0 * u2 + 6.0 * u
            let dh11 = 3.0 * u2 - 2.0 * u
            let vel = (s0.pos * dh00 + m0 * dh10 + s1.pos * dh01 + m1 * dh11) / dt
            return SampledState(pos: pos, vel: vel, yaw: yaw, status: .interpolated, extrapDuration: 0)
        }
    }
}

// MARK: - Clock-Skewed Interpolator with Smooth Post-Drop Recovery

public struct SnapshotInterpolator {
    public let config: SnapshotInterpConfig
    public private(set) var buffer: SnapshotBuffer
    public private(set) var estServerTime: Double = 0.0
    public private(set) var targetClockOffset: Double = 0.0
    public private(set) var initialized: Bool = false
    public private(set) var clockSnapCount: Int = 0
    public private(set) var recoveryOffset: SIMD2<Double> = .zero

    private var lastRenderedPos: SIMD2<Double>?
    private var wasExtrapolating: Bool = false

    public init(config: SnapshotInterpConfig = .default) {
        self.config = config
        self.buffer = SnapshotBuffer(maxCount: config.maxBufferCount)
    }

    @discardableResult
    public mutating func receive(_ snap: EntitySnapshot, atLocalTime localTime: Double) -> Bool {
        let inserted = buffer.push(snap)
        let measuredOffset = snap.serverTime - localTime
        if !initialized {
            initialized = true
            targetClockOffset = measuredOffset
            estServerTime = snap.serverTime
        } else {
            let currentEstOffset = estServerTime - localTime
            let rawErr = measuredOffset - currentEstOffset
            if abs(rawErr) > config.clockSnapThreshold {
                // Hard snap on large discontinuity (e.g. pause / resume)
                targetClockOffset = measuredOffset
                estServerTime = snap.serverTime
                clockSnapCount += 1
            } else {
                // Low-pass filter target offset so packet arrival jitter does not rock the clock
                targetClockOffset += (measuredOffset - targetClockOffset) * config.clockFilterAlpha
            }
        }
        return inserted
    }

    public mutating func advanceAndSample(
        localTime: Double,
        dt: Double,
        mode: InterpMode = .cubicHermite
    ) -> SampledState {
        guard initialized else {
            return SampledState(pos: .zero, vel: .zero, yaw: 0, status: .empty, extrapDuration: 0)
        }

        // Smooth bounded clock-skew correction (strictly monotonic forward progression)
        let desiredServerTime = localTime + targetClockOffset
        let predictedNext = estServerTime + dt
        let skewErr = desiredServerTime - predictedNext
        let maxAdjust = config.maxClockSkewRatio * dt
        let adjust = max(-maxAdjust, min(maxAdjust, skewErr * 0.25))
        estServerTime = predictedNext + adjust

        let renderTime = estServerTime - config.interpDelay
        let raw = buffer.sample(at: renderTime, mode: mode, maxExtrapSec: config.maxExtrapSec)

        let isNowExtrap = (raw.status == .extrapolated || raw.status == .clamped)
        if wasExtrapolating && raw.status == .interpolated, let prev = lastRenderedPos {
            let delta = prev - raw.pos
            if simd_length(delta) < config.hardSnapDistance {
                recoveryOffset = delta
            } else {
                recoveryOffset = .zero
            }
        }

        if simd_length(recoveryOffset) > 1e-9 {
            recoveryOffset *= exp(-config.recoverySmoothRate * dt)
            if simd_length(recoveryOffset) < 1e-6 {
                recoveryOffset = .zero
            }
        }

        wasExtrapolating = isNowExtrap
        let finalPos = raw.pos + recoveryOffset
        lastRenderedPos = finalPos

        return SampledState(
            pos: finalPos,
            vel: raw.vel,
            yaw: raw.yaw,
            status: raw.status,
            extrapDuration: raw.extrapDuration
        )
    }
}
