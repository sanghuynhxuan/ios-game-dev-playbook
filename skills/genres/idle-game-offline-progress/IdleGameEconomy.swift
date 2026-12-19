import Foundation

/// Normalized base-10 floating representation: value = mantissa * 10^exponent
/// where |mantissa| in [1, 10) for non-zero values, and (0, 0) for zero.
/// Supports exponents up to +/- 9e18 without IEEE-754 Double overflow (1e308).
public struct BigNum: Comparable, Equatable {
    public let mantissa: Double
    public let exponent: Int64

    public static let zero = BigNum(rawMantissa: 0.0, rawExponent: 0)
    public static let one = BigNum(rawMantissa: 1.0, rawExponent: 0)

    private init(rawMantissa: Double, rawExponent: Int64) {
        self.mantissa = rawMantissa
        self.exponent = rawExponent
    }

    public init(mantissa: Double, exponent: Int64) {
        if !mantissa.isFinite || mantissa == 0.0 {
            self.mantissa = 0.0
            self.exponent = 0
            return
        }
        let sign = mantissa < 0.0 ? -1.0 : 1.0
        var m = abs(mantissa)
        var e = exponent
        let shift = Int64(floor(log10(m)))
        if shift != 0 {
            m /= pow(10.0, Double(shift))
            e &+= shift
        }
        while m >= 10.0 {
            m *= 0.1
            e &+= 1
        }
        while m < 1.0 && m > 0.0 {
            m *= 10.0
            e &-= 1
        }
        self.mantissa = sign * m
        self.exponent = e
    }

    public init(_ value: Double) {
        self.init(mantissa: value, exponent: 0)
    }

    public init(_ value: Int64) {
        self.init(mantissa: Double(value), exponent: 0)
    }

    public var isZero: Bool { mantissa == 0.0 }
    public var isNegative: Bool { mantissa < 0.0 }

    public var log10Value: Double {
        precondition(mantissa > 0.0, "log10 requires positive BigNum")
        return log10(mantissa) + Double(exponent)
    }

    public func toDouble() -> Double {
        if isZero { return 0.0 }
        if exponent > 308 { return mantissa > 0 ? .infinity : -.infinity }
        if exponent < -308 { return 0.0 }
        return mantissa * pow(10.0, Double(exponent))
    }

    public static prefix func - (x: BigNum) -> BigNum {
        if x.isZero { return .zero }
        return BigNum(rawMantissa: -x.mantissa, rawExponent: x.exponent)
    }

    public static func + (lhs: BigNum, rhs: BigNum) -> BigNum {
        if lhs.isZero { return rhs }
        if rhs.isZero { return lhs }
        let big = lhs.exponent >= rhs.exponent ? lhs : rhs
        let small = lhs.exponent >= rhs.exponent ? rhs : lhs
        let diff = big.exponent - small.exponent
        if diff > 16 {
            return big
        }
        let scaledSmall = small.mantissa * pow(10.0, Double(-diff))
        let sum = big.mantissa + scaledSmall
        if abs(sum) < 1e-15 * abs(big.mantissa) {
            return .zero
        }
        return BigNum(mantissa: sum, exponent: big.exponent)
    }

    public static func - (lhs: BigNum, rhs: BigNum) -> BigNum {
        return lhs + (-rhs)
    }

    public static func * (lhs: BigNum, rhs: BigNum) -> BigNum {
        if lhs.isZero || rhs.isZero { return .zero }
        return BigNum(mantissa: lhs.mantissa * rhs.mantissa, exponent: lhs.exponent &+ rhs.exponent)
    }

    public static func / (lhs: BigNum, rhs: BigNum) -> BigNum {
        precondition(!rhs.isZero, "Division by zero BigNum")
        if lhs.isZero { return .zero }
        return BigNum(mantissa: lhs.mantissa / rhs.mantissa, exponent: lhs.exponent &- rhs.exponent)
    }

    public func powDouble(_ p: Double) -> BigNum {
        if p == 0.0 { return .one }
        if isZero { return .zero }
        precondition(mantissa > 0.0, "powDouble requires positive base")
        let logRes = p * log10Value
        let expFloor = Int64(floor(logRes))
        let frac = logRes - Double(expFloor)
        return BigNum(mantissa: pow(10.0, frac), exponent: expFloor)
    }

    public static func < (lhs: BigNum, rhs: BigNum) -> Bool {
        if lhs.isZero && rhs.isZero { return false }
        if lhs.isNegative != rhs.isNegative { return lhs.isNegative }
        if lhs.isZero { return rhs.mantissa > 0.0 }
        if rhs.isZero { return lhs.mantissa < 0.0 }
        if lhs.exponent != rhs.exponent {
            return lhs.isNegative ? (lhs.exponent > rhs.exponent) : (lhs.exponent < rhs.exponent)
        }
        return lhs.mantissa < rhs.mantissa
    }

    public static func == (lhs: BigNum, rhs: BigNum) -> Bool {
        if lhs.isZero && rhs.isZero { return true }
        return lhs.exponent == rhs.exponent && abs(lhs.mantissa - rhs.mantissa) <= 1e-12
    }

    public func approxEqual(_ other: BigNum, relativeTolerance: Double = 1e-9) -> Bool {
        if isZero && other.isZero { return true }
        if isZero || other.isZero { return false }
        let diff = self - other
        if diff.isZero { return true }
        let scale = max(abs(self.mantissa), abs(other.mantissa))
        let maxExp = max(self.exponent, other.exponent)
        let ref = BigNum(mantissa: scale, exponent: maxExp)
        let ratio = BigNum(mantissa: abs(diff.mantissa), exponent: diff.exponent) / ref
        return ratio.toDouble() <= relativeTolerance
    }

    public func formatted() -> String {
        if isZero { return "0" }
        let prefix = isNegative ? "-" : ""
        let absVal = isNegative ? -self : self
        if absVal.exponent < 3 {
            return String(format: "%@%.2f", prefix, absVal.toDouble())
        }
        let suffixes: [(Int64, String)] = [
            (3, "K"),
            (6, "M"),
            (9, "B"),
            (12, "T"),
        ]
        if absVal.exponent < 15 {
            let groupExp = (absVal.exponent / 3) * 3
            let suffix = suffixes.first(where: { $0.0 == groupExp })?.1 ?? ""
            let scaled = absVal.mantissa * pow(10.0, Double(absVal.exponent - groupExp))
            return String(format: "%@%.2f%@", prefix, scaled, suffix)
        }
        return String(format: "%@%.2fe%lld", prefix, absVal.mantissa, absVal.exponent)
    }
}

public struct Generator {
    public let id: String
    public let baseCost: BigNum
    public let growthRate: Double
    public let baseProductionPerSec: BigNum
    public var owned: Int64

    public init(id: String, baseCost: BigNum, growthRate: Double, baseProductionPerSec: BigNum, owned: Int64 = 0) {
        self.id = id
        self.baseCost = baseCost
        self.growthRate = growthRate
        self.baseProductionPerSec = baseProductionPerSec
        self.owned = owned
    }

    public var totalProductionPerSec: BigNum {
        return baseProductionPerSec * BigNum(owned)
    }

    public func costForSingle(atOwned n: Int64) -> BigNum {
        return baseCost * BigNum(growthRate).powDouble(Double(n))
    }

    public var nextUnitCost: BigNum {
        return costForSingle(atOwned: owned)
    }

    /// Exact geometric series cost for buying `count` units starting from `owned`:
    /// cost = baseCost * r^owned * (r^count - 1) / (r - 1)
    public func costForBulk(count: Int64) -> BigNum {
        if count <= 0 { return .zero }
        if count == 1 { return nextUnitCost }
        let r = BigNum(growthRate)
        let first = nextUnitCost
        let rPowK = r.powDouble(Double(count))
        let denom = BigNum(growthRate - 1.0)
        return first * (rPowK - .one) / denom
    }

    /// Closed-form affordable unit count with +/-1 precision refinement so it matches
    /// iterative single-unit purchasing even on exact floating boundaries.
    public func buyMax(currency: BigNum) -> (count: Int64, totalCost: BigNum) {
        let first = nextUnitCost
        if currency < first { return (0, .zero) }

        let rMinus1 = BigNum(growthRate - 1.0)
        let inner = (currency / first) * rMinus1 + .one
        let kDouble = inner.log10Value / log10(growthRate)
        var k = max(Int64(1), Int64(floor(kDouble)))

        // Precision refinement guards against log10 rounding off-by-one at exact boundaries
        while costForBulk(count: k + 1) <= currency {
            k += 1
        }
        while k > 0 && costForBulk(count: k) > currency {
            k -= 1
        }
        return (k, costForBulk(count: k))
    }

    @discardableResult
    public mutating func purchaseBulk(count: Int64, currency: inout BigNum) -> Bool {
        guard count > 0 else { return false }
        let cost = costForBulk(count: count)
        guard currency >= cost else { return false }
        currency = currency - cost
        owned += count
        return true
    }
}

public enum TamperFlag: String, Equatable {
    case none
    case backwardClockJump
    case monotonicClockMismatch
    case suspiciousForwardJump
}

public struct OfflineConfig {
    public var hardCapSeconds: Double = 8.0 * 3600.0            // 8 hours hard cap
    public var fullEfficiencyKneeSeconds: Double = 2.0 * 3600.0 // 2 hours at 100% rate
    public var monotonicToleranceSeconds: Double = 60.0         // allowed drift between wall and monotonic
    public var suspiciousForwardThresholdSeconds: Double = 30.0 * 86400.0 // 30 days unverified jump
    public var quarantineCapSeconds: Double = 3600.0            // max fallback cap when suspicious jump flagged

    public init() {}
}

public struct OfflineProgressResult {
    public let rawElapsedSeconds: Double
    public let cappedElapsedSeconds: Double
    public let effectiveSeconds: Double
    public let earned: BigNum
    public let tamperFlag: TamperFlag
}

public struct OfflineProgressSimulator {
    public let config: OfflineConfig

    public init(config: OfflineConfig = OfflineConfig()) {
        self.config = config
    }

    /// Continuous diminishing-return effective-time curve:
    /// - 0..knee: 100% rate (effective = t)
    /// - knee..hardCap: marginal rate = sqrt(knee / s), integral = knee + 2*sqrt(knee)*(sqrt(t) - sqrt(knee))
    public func effectiveSeconds(forCappedSeconds t: Double) -> Double {
        let clamped = max(0.0, min(t, config.hardCapSeconds))
        let knee = config.fullEfficiencyKneeSeconds
        if clamped <= knee {
            return clamped
        }
        let sqrtKnee = knee.squareRoot()
        return knee + 2.0 * sqrtKnee * (clamped.squareRoot() - sqrtKnee)
    }

    public func evaluate(
        productionPerSec: BigNum,
        lastSaveWallTime: Double,
        currentWallTime: Double,
        lastMonotonicUptime: Double? = nil,
        currentMonotonicUptime: Double? = nil,
        trustedServerDelta: Double? = nil
    ) -> OfflineProgressResult {
        // 1. If a trustworthy server delta is provided, it overrides local wall-clock tampering
        if let serverDelta = trustedServerDelta {
            if serverDelta < -1.0 {
                return OfflineProgressResult(rawElapsedSeconds: serverDelta, cappedElapsedSeconds: 0, effectiveSeconds: 0, earned: .zero, tamperFlag: .backwardClockJump)
            }
            let raw = max(0.0, serverDelta)
            let capped = min(raw, config.hardCapSeconds)
            let eff = effectiveSeconds(forCappedSeconds: capped)
            return OfflineProgressResult(
                rawElapsedSeconds: raw,
                cappedElapsedSeconds: capped,
                effectiveSeconds: eff,
                earned: productionPerSec * BigNum(eff),
                tamperFlag: .none
            )
        }

        let wallDelta = currentWallTime - lastSaveWallTime

        // 2. Reject backward clock jumps
        if wallDelta < -1.0 {
            return OfflineProgressResult(
                rawElapsedSeconds: wallDelta,
                cappedElapsedSeconds: 0.0,
                effectiveSeconds: 0.0,
                earned: .zero,
                tamperFlag: .backwardClockJump
            )
        }

        // 3. Same-boot monotonic uptime check detects local clock fast-forwarding
        if let m0 = lastMonotonicUptime, let m1 = currentMonotonicUptime, m1 >= m0 {
            let monoDelta = m1 - m0
            if wallDelta - monoDelta > config.monotonicToleranceSeconds {
                let capped = min(monoDelta, config.hardCapSeconds)
                let eff = effectiveSeconds(forCappedSeconds: capped)
                return OfflineProgressResult(
                    rawElapsedSeconds: wallDelta,
                    cappedElapsedSeconds: capped,
                    effectiveSeconds: eff,
                    earned: productionPerSec * BigNum(eff),
                    tamperFlag: .monotonicClockMismatch
                )
            }
        }

        // 4. Flag and strictly cap unverified huge forward jumps
        if wallDelta > config.suspiciousForwardThresholdSeconds {
            let capped = min(config.quarantineCapSeconds, config.hardCapSeconds)
            let eff = effectiveSeconds(forCappedSeconds: capped)
            return OfflineProgressResult(
                rawElapsedSeconds: wallDelta,
                cappedElapsedSeconds: capped,
                effectiveSeconds: eff,
                earned: productionPerSec * BigNum(eff),
                tamperFlag: .suspiciousForwardJump
            )
        }

        let raw = max(0.0, wallDelta)
        let capped = min(raw, config.hardCapSeconds)
        let eff = effectiveSeconds(forCappedSeconds: capped)
        return OfflineProgressResult(
            rawElapsedSeconds: raw,
            cappedElapsedSeconds: capped,
            effectiveSeconds: eff,
            earned: productionPerSec * BigNum(eff),
            tamperFlag: .none
        )
    }
}
