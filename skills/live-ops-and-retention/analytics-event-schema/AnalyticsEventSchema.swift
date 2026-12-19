import Foundation

// MARK: - Deterministic Hashing (FNV-1a 64-bit + SplitMix64 finalizer)

public func stableHash64(_ text: String) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for byte in text.utf8 {
        h ^= UInt64(byte)
        h &*= 0x00000100000001b3
    }
    // SplitMix64 avalanche finalizer
    h ^= h >> 30
    h &*= 0xbf58476d1ce4e5b9
    h ^= h >> 27
    h &*= 0x94d049bb133111eb
    h ^= h >> 31
    return h
}

/// Maps a 64-bit hash uniformly onto [0.0, 1.0) using the top 53 mantissa bits.
public func unitUniform(salt: String, eventName: String, userId: String) -> Double {
    let h = stableHash64("\(salt):\(eventName):\(userId)")
    let top53 = h >> 11
    return Double(top53) * (1.0 / Double(UInt64(1) << 53))
}

// MARK: - Snake Case Naming Validator

/// Validates `^[a-z][a-z0-9_]{1,39}$` using pure ASCII scalar checks.
public func isValidSnakeCase(_ identifier: String) -> Bool {
    let bytes = Array(identifier.utf8)
    guard bytes.count >= 2 && bytes.count <= 40 else { return false }
    // First byte must be 'a'...'z'
    guard bytes[0] >= 97 && bytes[0] <= 122 else { return false }
    for b in bytes.dropFirst() {
        let isLower = (b >= 97 && b <= 122)
        let isDigit = (b >= 48 && b <= 57)
        let isUnderscore = (b == 95)
        if !(isLower || isDigit || isUnderscore) {
            return false
        }
    }
    return true
}

// MARK: - Typed Schema Model

public enum ParamValue: Equatable {
    case int(Int)
    case double(Double)
    case bool(Bool)
    case string(String)

    public var typeName: String {
        switch self {
        case .int: return "int"
        case .double: return "double"
        case .bool: return "bool"
        case .string: return "string"
        }
    }
}

public enum ParamRule: Equatable {
    case int(min: Int?, max: Int?)
    case double(min: Double?, max: Double?)
    case bool
    case string(allowedValues: Set<String>?, maxLength: Int)

    public var expectedTypeName: String {
        switch self {
        case .int: return "int"
        case .double: return "double"
        case .bool: return "bool"
        case .string: return "string"
        }
    }
}

public struct ParamSpec: Equatable {
    public let name: String
    public let rule: ParamRule
    public let required: Bool

    public init(name: String, rule: ParamRule, required: Bool = true) {
        self.name = name
        self.rule = rule
        self.required = required
    }
}

public enum EventPriority: String, Equatable {
    case normal
    case critical
}

public struct EventSchema: Equatable {
    public let name: String
    public let priority: EventPriority
    /// Fraction of users sampled in [0.0, 1.0]. Critical events always sample at 1.0.
    public let sampleRate: Double
    public let params: [String: ParamSpec]

    public init(name: String, priority: EventPriority = .normal, sampleRate: Double = 1.0, params: [ParamSpec]) {
        self.name = name
        self.priority = priority
        self.sampleRate = priority == .critical ? 1.0 : min(1.0, max(0.0, sampleRate))
        var map: [String: ParamSpec] = [:]
        for spec in params {
            map[spec.name] = spec
        }
        self.params = map
    }
}

public enum RegistryError: Error, Equatable {
    case invalidEventName(String)
    case invalidParamName(event: String, param: String)
    case duplicateSchema(String)
}

public struct SchemaRegistry {
    private var schemas: [String: EventSchema] = [:]

    public init() {}

    public mutating func register(_ schema: EventSchema) throws {
        guard isValidSnakeCase(schema.name) else {
            throw RegistryError.invalidEventName(schema.name)
        }
        for key in schema.params.keys {
            guard isValidSnakeCase(key) else {
                throw RegistryError.invalidParamName(event: schema.name, param: key)
            }
        }
        guard schemas[schema.name] == nil else {
            throw RegistryError.duplicateSchema(schema.name)
        }
        schemas[schema.name] = schema
    }

    public func schema(for eventName: String) -> EventSchema? {
        schemas[eventName]
    }
}

// MARK: - PII & Secret Scanner

public enum PIIPolicy: Equatable {
    case reject
    case redact
}

public enum PIIMatchKind: String, Equatable {
    case email = "EMAIL"
    case phone = "PHONE"
    case secretToken = "SECRET_TOKEN"
}

public struct PIIScanResult: Equatable {
    public let sanitizedText: String
    public let findings: [PIIMatchKind]
}

public enum PIIScanner {
    private static let emailRegex = try! NSRegularExpression(
        pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#,
        options: []
    )
    private static let phoneRegex = try! NSRegularExpression(
        pattern: #"(?<!\d)(?:\+?\d{1,3}[\s.\-]?)?(?:\(\d{3}\)|\d{3})[\s.\-]?\d{3}[\s.\-]?\d{4}(?!\d)"#,
        options: []
    )
    private static let tokenRegex = try! NSRegularExpression(
        pattern: #"(?:Bearer\s+[A-Za-z0-9._\-]{8,}|(?:sk_live_|pk_live_|ghp_|tok_live_|xoxb-)[A-Za-z0-9._\-]{6,}|eyJ[A-Za-z0-9_\-]{6,}\.[A-Za-z0-9_\-]{6,})"#,
        options: []
    )

    public static func scan(_ input: String) -> PIIScanResult {
        var text = input
        var findings: [PIIMatchKind] = []

        let patterns: [(NSRegularExpression, PIIMatchKind)] = [
            (tokenRegex, .secretToken),
            (emailRegex, .email),
            (phoneRegex, .phone),
        ]

        for (regex, kind) in patterns {
            let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
            let matches = regex.matches(in: text, options: [], range: nsRange)
            if !matches.isEmpty {
                findings.append(kind)
                text = regex.stringByReplacingMatches(
                    in: text,
                    options: [],
                    range: nsRange,
                    withTemplate: "[REDACTED_\(kind.rawValue)]"
                )
            }
        }

        return PIIScanResult(sanitizedText: text, findings: findings)
    }
}

// MARK: - Telemetry Pipeline & Bounded Batch Queue

public struct QueuedEvent: Equatable {
    public let sequenceId: UInt64
    public let name: String
    public let userId: String
    public let timestamp: Double
    public let priority: EventPriority
    public let params: [String: ParamValue]
}

public enum RejectionReason: Equatable {
    case invalidEventName(String)
    case unknownEvent(String)
    case invalidParamName(String)
    case unknownParam(String)
    case missingRequiredParam(String)
    case typeMismatch(param: String, expected: String, actual: String)
    case numericOutOfRange(param: String)
    case disallowedStringValue(param: String, value: String)
    case stringTooLong(param: String, maxLength: Int)
    case piiDetected(param: String, kinds: [PIIMatchKind])
}

public enum TrackOutcome: Equatable {
    case queued(sequenceId: UInt64, redactedParams: Int)
    case sampledOut
    case rejected(RejectionReason)
    case droppedDueToQuota
}

public enum FlushTrigger: Equatable {
    case maxCount
    case maxAge
}

public struct PipelineConfig: Equatable {
    public let samplingSalt: String
    public let piiPolicy: PIIPolicy
    public let maxBatchCount: Int
    public let maxBatchAgeSeconds: Double
    public let maxBufferCapacity: Int

    public init(
        samplingSalt: String = "telemetry_v1",
        piiPolicy: PIIPolicy = .reject,
        maxBatchCount: Int = 20,
        maxBatchAgeSeconds: Double = 30.0,
        maxBufferCapacity: Int = 64
    ) {
        self.samplingSalt = samplingSalt
        self.piiPolicy = piiPolicy
        self.maxBatchCount = max(1, maxBatchCount)
        self.maxBatchAgeSeconds = max(0.1, maxBatchAgeSeconds)
        self.maxBufferCapacity = max(1, maxBufferCapacity)
    }
}

public struct PipelineStats: Equatable {
    public var acceptedCount: Int = 0
    public var sampledOutCount: Int = 0
    public var rejectedCount: Int = 0
    public var redactedFieldCount: Int = 0
    public var droppedNormalOnOverflow: Int = 0
    public var droppedCriticalOnOverflow: Int = 0
    public var flushedEventCount: Int = 0
    public var flushCount: Int = 0
}

public struct AnalyticsPipeline {
    public let registry: SchemaRegistry
    public let config: PipelineConfig
    public private(set) var buffer: [QueuedEvent] = []
    public private(set) var stats = PipelineStats()
    private var nextSequenceId: UInt64 = 1

    public init(registry: SchemaRegistry, config: PipelineConfig = PipelineConfig()) {
        self.registry = registry
        self.config = config
    }

    /// Evaluates whether a user is deterministically sampled in for a given event.
    public func isSampledIn(schema: EventSchema, userId: String) -> Bool {
        if schema.priority == .critical || schema.sampleRate >= 1.0 {
            return true
        }
        if schema.sampleRate <= 0.0 {
            return false
        }
        let u = unitUniform(salt: config.samplingSalt, eventName: schema.name, userId: userId)
        return u < schema.sampleRate
    }

    @discardableResult
    public mutating func track(
        eventName: String,
        userId: String,
        timestamp: Double,
        params: [String: ParamValue]
    ) -> TrackOutcome {
        guard isValidSnakeCase(eventName) else {
            stats.rejectedCount += 1
            return .rejected(.invalidEventName(eventName))
        }
        guard let schema = registry.schema(for: eventName) else {
            stats.rejectedCount += 1
            return .rejected(.unknownEvent(eventName))
        }

        // Validate param names and presence of unknown keys
        for key in params.keys.sorted() {
            guard isValidSnakeCase(key) else {
                stats.rejectedCount += 1
                return .rejected(.invalidParamName(key))
            }
            guard schema.params[key] != nil else {
                stats.rejectedCount += 1
                return .rejected(.unknownParam(key))
            }
        }

        // Validate required params, types, bounds, enums, and PII
        var cleanParams: [String: ParamValue] = [:]
        var redactedInEvent = 0

        for key in schema.params.keys.sorted() {
            let spec = schema.params[key]!
            guard let rawValue = params[key] else {
                if spec.required {
                    stats.rejectedCount += 1
                    return .rejected(.missingRequiredParam(key))
                }
                continue
            }

            switch (spec.rule, rawValue) {
            case (.int(let minVal, let maxVal), .int(let v)):
                if let lo = minVal, v < lo {
                    stats.rejectedCount += 1
                    return .rejected(.numericOutOfRange(param: key))
                }
                if let hi = maxVal, v > hi {
                    stats.rejectedCount += 1
                    return .rejected(.numericOutOfRange(param: key))
                }
                cleanParams[key] = .int(v)

            case (.double(let minVal, let maxVal), .double(let v)):
                guard v.isFinite else {
                    stats.rejectedCount += 1
                    return .rejected(.numericOutOfRange(param: key))
                }
                if let lo = minVal, v < lo {
                    stats.rejectedCount += 1
                    return .rejected(.numericOutOfRange(param: key))
                }
                if let hi = maxVal, v > hi {
                    stats.rejectedCount += 1
                    return .rejected(.numericOutOfRange(param: key))
                }
                cleanParams[key] = .double(v)

            case (.bool, .bool(let v)):
                cleanParams[key] = .bool(v)

            case (.string(let allowed, let maxLen), .string(let s)):
                if s.count > maxLen {
                    stats.rejectedCount += 1
                    return .rejected(.stringTooLong(param: key, maxLength: maxLen))
                }
                let scan = PIIScanner.scan(s)
                var finalString = s
                if !scan.findings.isEmpty {
                    switch config.piiPolicy {
                    case .reject:
                        stats.rejectedCount += 1
                        return .rejected(.piiDetected(param: key, kinds: scan.findings))
                    case .redact:
                        finalString = scan.sanitizedText
                        redactedInEvent += 1
                    }
                }
                if let allowedSet = allowed, !allowedSet.contains(finalString) {
                    stats.rejectedCount += 1
                    return .rejected(.disallowedStringValue(param: key, value: finalString))
                }
                cleanParams[key] = .string(finalString)

            default:
                stats.rejectedCount += 1
                return .rejected(.typeMismatch(
                    param: key,
                    expected: spec.rule.expectedTypeName,
                    actual: rawValue.typeName
                ))
            }
        }

        // Deterministic per-user / per-event sampling
        guard isSampledIn(schema: schema, userId: userId) else {
            stats.sampledOutCount += 1
            return .sampledOut
        }

        // Bounded offline ring-drop policy
        if buffer.count >= config.maxBufferCapacity {
            if let oldestNormalIdx = buffer.firstIndex(where: { $0.priority == .normal }) {
                buffer.remove(at: oldestNormalIdx)
                stats.droppedNormalOnOverflow += 1
            } else if schema.priority == .critical {
                // Buffer is 100% critical; drop oldest critical to admit newest critical.
                buffer.removeFirst()
                stats.droppedCriticalOnOverflow += 1
            } else {
                // Buffer is 100% critical; refuse incoming normal event.
                stats.droppedNormalOnOverflow += 1
                return .droppedDueToQuota
            }
        }

        let seq = nextSequenceId
        nextSequenceId += 1
        let queued = QueuedEvent(
            sequenceId: seq,
            name: schema.name,
            userId: userId,
            timestamp: timestamp,
            priority: schema.priority,
            params: cleanParams
        )
        buffer.append(queued)
        stats.acceptedCount += 1
        stats.redactedFieldCount += redactedInEvent
        return .queued(sequenceId: seq, redactedParams: redactedInEvent)
    }

    /// Checks whether the offline queue should flush now based on count or oldest event age.
    public func pendingFlushTrigger(now: Double) -> FlushTrigger? {
        guard !buffer.isEmpty else { return nil }
        if buffer.count >= config.maxBatchCount {
            return .maxCount
        }
        if let oldest = buffer.first, (now - oldest.timestamp) >= config.maxBatchAgeSeconds {
            return .maxAge
        }
        return nil
    }

    /// Flushes up to `maxBatchCount` events in FIFO order if a trigger fires (or when forced).
    public mutating func flushIfNeeded(now: Double, force: Bool = false) -> [QueuedEvent] {
        guard !buffer.isEmpty else { return [] }
        if !force && pendingFlushTrigger(now: now) == nil {
            return []
        }
        let count = min(config.maxBatchCount, buffer.count)
        let batch = Array(buffer.prefix(count))
        buffer.removeFirst(count)
        stats.flushedEventCount += batch.count
        stats.flushCount += 1
        return batch
    }
}
