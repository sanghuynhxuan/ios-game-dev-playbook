import Foundation

// MARK: - Stable 64-bit Hashing (FNV-1a + SplitMix64 Finalizer)

public func fnv1aSplitMix64(_ input: String) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for b in input.utf8 {
        h ^= UInt64(b)
        h &*= 0x00000100000001b3
    }
    h ^= h >> 30
    h &*= 0xbf58476d1ce4e5b9
    h ^= h >> 27
    h &*= 0x94d049bb133111eb
    h ^= h >> 31
    return h
}

/// Maps `"\(salt):\(experimentId):\(userId)"` uniformly to basis points in `[0, 10000)`.
public func bucketBasisPoints(salt: String, experimentId: String, userId: String) -> Int {
    let h = fnv1aSplitMix64("\(salt):\(experimentId):\(userId)")
    return Int(h % 10_000)
}

// MARK: - Experiment, Layer, and Exposure Models

public struct Variant: Equatable {
    public let id: String
    /// Weight in basis points (100 bps = 1%). Weights in an experiment must sum to 10,000.
    public let weightBps: Int

    public init(id: String, weightBps: Int) {
        self.id = id
        self.weightBps = weightBps
    }
}

public struct ExperimentConfig: Equatable {
    public let id: String
    public let salt: String
    public let controlVariantId: String
    public let variants: [Variant]
    /// Traffic allocation in basis points `[0, 10000]` (e.g. 2000 = 20%, 5000 = 50%).
    public var allocationBps: Int
    /// Kill-switch: when false, every user falls back to `controlVariantId` with no exposure logged.
    public var enabled: Bool
    /// Optional mutual-exclusion layer membership.
    public let layerId: String?

    public init(
        id: String,
        salt: String,
        controlVariantId: String,
        variants: [Variant],
        allocationBps: Int = 10_000,
        enabled: Bool = true,
        layerId: String? = nil
    ) {
        self.id = id
        self.salt = salt
        self.controlVariantId = controlVariantId
        self.variants = variants
        self.allocationBps = min(10_000, max(0, allocationBps))
        self.enabled = enabled
        self.layerId = layerId
    }

    public func isValid() -> Bool {
        guard !id.isEmpty, !variants.isEmpty else { return false }
        guard variants.contains(where: { $0.id == controlVariantId }) else { return false }
        var total = 0
        var seen = Set<String>()
        for v in variants {
            guard v.weightBps > 0, !seen.contains(v.id) else { return false }
            seen.insert(v.id)
            total += v.weightBps
        }
        return total == 10_000
    }
}

public struct LayerSlot: Equatable {
    public let experimentId: String
    /// Half-open basis-point interval inside `0..<10_000`.
    public let range: Range<Int>

    public init(experimentId: String, range: Range<Int>) {
        self.experimentId = experimentId
        self.range = range
    }
}

public struct MutualExclusionLayer: Equatable {
    public let id: String
    public let salt: String
    public let slots: [LayerSlot]

    public init(id: String, salt: String, slots: [LayerSlot]) {
        self.id = id
        self.salt = salt
        self.slots = slots
    }

    /// Verifies all slots lie within `0..<10_000` and no two slots overlap.
    public func isValid() -> Bool {
        let sorted = slots.sorted { $0.range.lowerBound < $1.range.lowerBound }
        var lastEnd = 0
        for slot in sorted {
            guard slot.range.lowerBound >= 0, slot.range.upperBound <= 10_000, !slot.range.isEmpty else {
                return false
            }
            if slot.range.lowerBound < lastEnd {
                return false
            }
            lastEnd = slot.range.upperBound
        }
        return true
    }

    /// Returns the single experiment ID granted to `userId` in this layer, or nil if in an unallocated gap.
    public func assignedExperimentId(for userId: String) -> String? {
        let bps = bucketBasisPoints(salt: salt, experimentId: id, userId: userId)
        for slot in slots where slot.range.contains(bps) {
            return slot.experimentId
        }
        return nil
    }
}

public enum AssignmentStatus: Equatable {
    case enrolled
    case disabledKillSwitch
    case excludedByLayer
    case outsideTrafficAllocation
}

public struct AssignmentResult: Equatable {
    public let experimentId: String
    public let variantId: String
    public let status: AssignmentStatus
    public let gateBps: Int
    public let variantBps: Int

    public var isActiveExperimentMember: Bool {
        status == .enrolled
    }
}

public struct ExposureEvent: Equatable {
    public let sessionId: String
    public let userId: String
    public let experimentId: String
    public let variantId: String
    public let timestamp: Double
}

public struct ExposureTracker {
    private struct Key: Hashable {
        let sessionId: String
        let userId: String
        let experimentId: String
    }

    private var seen = Set<Key>()
    public private(set) var events: [ExposureEvent] = []

    public init() {}

    /// Records the first exposure for `(sessionId, userId, experimentId)`. Returns true if newly recorded.
    @discardableResult
    public mutating func recordIfFirst(
        sessionId: String,
        userId: String,
        assignment: AssignmentResult,
        timestamp: Double
    ) -> Bool {
        guard assignment.isActiveExperimentMember else { return false }
        let key = Key(sessionId: sessionId, userId: userId, experimentId: assignment.experimentId)
        guard !seen.contains(key) else { return false }
        seen.insert(key)
        events.append(ExposureEvent(
            sessionId: sessionId,
            userId: userId,
            experimentId: assignment.experimentId,
            variantId: assignment.variantId,
            timestamp: timestamp
        ))
        return true
    }
}

// MARK: - Bucketing Engine

public enum EngineConfigError: Error, Equatable {
    case invalidExperiment(String)
    case invalidLayer(String)
    case unknownLayer(String)
}

public struct ABTestEngine {
    public private(set) var experiments: [String: ExperimentConfig] = [:]
    public private(set) var layers: [String: MutualExclusionLayer] = [:]
    public var exposureTracker = ExposureTracker()

    public init() {}

    public mutating func registerLayer(_ layer: MutualExclusionLayer) throws {
        guard layer.isValid() else {
            throw EngineConfigError.invalidLayer(layer.id)
        }
        layers[layer.id] = layer
    }

    public mutating func registerExperiment(_ config: ExperimentConfig) throws {
        guard config.isValid() else {
            throw EngineConfigError.invalidExperiment(config.id)
        }
        if let lid = config.layerId, layers[lid] == nil {
            throw EngineConfigError.unknownLayer(lid)
        }
        experiments[config.id] = config
    }

    public mutating func updateAllocation(experimentId: String, allocationBps: Int) {
        guard var exp = experiments[experimentId] else { return }
        exp.allocationBps = min(10_000, max(0, allocationBps))
        experiments[experimentId] = exp
    }

    public mutating func setEnabled(experimentId: String, enabled: Bool) {
        guard var exp = experiments[experimentId] else { return }
        exp.enabled = enabled
        experiments[experimentId] = exp
    }

    /// Evaluates deterministic assignment without logging an exposure.
    public func assign(experimentId: String, userId: String) -> AssignmentResult? {
        guard let exp = experiments[experimentId] else { return nil }

        // 1. Kill-switch check
        guard exp.enabled else {
            return AssignmentResult(
                experimentId: exp.id,
                variantId: exp.controlVariantId,
                status: .disabledKillSwitch,
                gateBps: -1,
                variantBps: -1
            )
        }

        // 2. Mutual-exclusion layer check
        if let lid = exp.layerId, let layer = layers[lid] {
            if layer.assignedExperimentId(for: userId) != exp.id {
                return AssignmentResult(
                    experimentId: exp.id,
                    variantId: exp.controlVariantId,
                    status: .excludedByLayer,
                    gateBps: -1,
                    variantBps: -1
                )
            }
        }

        // 3. Monotonic traffic allocation gate (independent hash domain from variant hash!)
        let gateBps = bucketBasisPoints(salt: "\(exp.salt):gate", experimentId: exp.id, userId: userId)
        guard gateBps < exp.allocationBps else {
            return AssignmentResult(
                experimentId: exp.id,
                variantId: exp.controlVariantId,
                status: .outsideTrafficAllocation,
                gateBps: gateBps,
                variantBps: -1
            )
        }

        // 4. Weighted variant selection (independent of allocationBps -> 0% churn on ramp!)
        let variantBps = bucketBasisPoints(salt: exp.salt, experimentId: exp.id, userId: userId)
        var cumulative = 0
        var chosen = exp.controlVariantId
        for v in exp.variants {
            cumulative += v.weightBps
            if variantBps < cumulative {
                chosen = v.id
                break
            }
        }

        return AssignmentResult(
            experimentId: exp.id,
            variantId: chosen,
            status: .enrolled,
            gateBps: gateBps,
            variantBps: variantBps
        )
    }

    /// Evaluates deterministic assignment and deduplicates session exposure logging.
    public mutating func assignAndTrack(
        experimentId: String,
        userId: String,
        sessionId: String,
        timestamp: Double
    ) -> AssignmentResult? {
        guard let result = assign(experimentId: experimentId, userId: userId) else {
            return nil
        }
        exposureTracker.recordIfFirst(
            sessionId: sessionId,
            userId: userId,
            assignment: result,
            timestamp: timestamp
        )
        return result
    }
}

// MARK: - Chi-Squared Goodness-of-Fit Statistics

public struct ChiSquaredResult {
    public let chiSquared: Double
    public let degreesOfFreedom: Int
    public let pValue: Double
}

/// Computes Pearson's chi-squared statistic and exact p-value for df = 1 or df = 2.
public func chiSquaredGoodnessOfFit(observed: [Int], weightsBps: [Int]) -> ChiSquaredResult {
    precondition(observed.count == weightsBps.count && observed.count >= 2)
    let total = Double(observed.reduce(0, +))
    let weightSum = Double(weightsBps.reduce(0, +))
    var stat = 0.0
    for (obs, w) in zip(observed, weightsBps) {
        let expected = total * (Double(w) / weightSum)
        let diff = Double(obs) - expected
        stat += (diff * diff) / expected
    }
    let df = observed.count - 1
    let pValue: Double
    if df == 1 {
        // Exact survival function for chi^2(df=1): erfc(sqrt(x / 2))
        pValue = erfc(sqrt(stat / 2.0))
    } else if df == 2 {
        // Exact survival function for chi^2(df=2): exp(-x / 2)
        pValue = exp(-stat / 2.0)
    } else {
        // Wilson-Hilferty normal approximation for df >= 3
        let k = Double(df)
        let z = (pow(stat / k, 1.0 / 3.0) - (1.0 - 2.0 / (9.0 * k))) / sqrt(2.0 / (9.0 * k))
        pValue = 0.5 * erfc(z / sqrt(2.0))
    }
    return ChiSquaredResult(chiSquared: stat, degreesOfFreedom: df, pValue: pValue)
}
