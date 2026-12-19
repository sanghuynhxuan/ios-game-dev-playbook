import Foundation

// MARK: - Semantic Versioning (major.minor.patch)

public struct SemVer: Comparable, Equatable, Hashable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
    }

    public init?(parsing string: String) {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        guard let maj = Int(parts[0]), let min = Int(parts[1]), let pat = Int(parts[2]),
              maj >= 0, min >= 0, pat >= 0 else {
            return nil
        }
        // Reject leading signs like "+1"
        for p in parts {
            guard !p.isEmpty && p.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        }
        self.major = maj
        self.minor = min
        self.patch = pat
    }

    public var description: String {
        "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

/// Half-open version range `[minInclusive, maxExclusive)`.
public struct VersionGate: Equatable {
    public let minInclusive: SemVer?
    public let maxExclusive: SemVer?

    public init(minInclusive: SemVer? = nil, maxExclusive: SemVer? = nil) {
        self.minInclusive = minInclusive
        self.maxExclusive = maxExclusive
    }

    public func allows(_ version: SemVer) -> Bool {
        if let lo = minInclusive, version < lo { return false }
        if let hi = maxExclusive, version >= hi { return false }
        return true
    }
}

// MARK: - Compile-Time Typed Schema

public enum ConfigValue: Equatable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)

    public var typeName: String {
        switch self {
        case .bool: return "bool"
        case .int: return "int"
        case .double: return "double"
        case .string: return "string"
        }
    }
}

public enum ConfigConstraint: Equatable {
    case bool
    case int(min: Int, max: Int)
    case double(min: Double, max: Double)
    case string(allowed: Set<String>?)

    public var expectedTypeName: String {
        switch self {
        case .bool: return "bool"
        case .int: return "int"
        case .double: return "double"
        case .string: return "string"
        }
    }
}

public struct ConfigKeySpec: Equatable {
    public let key: String
    public let defaultValue: ConfigValue
    public let constraint: ConfigConstraint

    public init(key: String, defaultValue: ConfigValue, constraint: ConfigConstraint) {
        self.key = key
        self.defaultValue = defaultValue
        self.constraint = constraint
    }
}

public struct ConfigSchema {
    public let specs: [String: ConfigKeySpec]

    public init(_ list: [ConfigKeySpec]) {
        var map: [String: ConfigKeySpec] = [:]
        for item in list {
            map[item.key] = item
        }
        self.specs = map
    }
}

// MARK: - Diagnostics & Snapshot

public enum ConfigDiagnostic: Equatable {
    case corruptPayload(String)
    case unknownKeyIgnored(String)
    case typeMismatch(key: String, expected: String, actual: String)
    case clampedInt(key: String, raw: Int, clamped: Int)
    case clampedDouble(key: String, raw: Double, clamped: Double)
    case disallowedEnum(key: String, value: String)
    case invalidVersionGate(key: String)
    case gatedByAppVersion(key: String, appVersion: String)
    case killSwitchTripped(key: String)
}

public struct ConfigSnapshot: Equatable {
    public let revision: Int
    public let values: [String: ConfigValue]
}

public struct ApplyReport: Equatable {
    public let accepted: Bool
    public let activeRevision: Int
    public let diagnostics: [ConfigDiagnostic]
}

// MARK: - Remote Config Store

public struct RemoteConfigStore {
    public let schema: ConfigSchema
    public let appVersion: SemVer
    public private(set) var activeSnapshot: ConfigSnapshot
    public private(set) var appliedPayloadCount: Int = 0
    public private(set) var rejectedPayloadCount: Int = 0

    public init(schema: ConfigSchema, appVersion: SemVer) {
        self.schema = schema
        self.appVersion = appVersion
        var defaults: [String: ConfigValue] = [:]
        for (k, spec) in schema.specs {
            defaults[k] = spec.defaultValue
        }
        self.activeSnapshot = ConfigSnapshot(revision: 0, values: defaults)
    }

    // Typed getters with safe compile-time fallbacks
    public func bool(for key: String) -> Bool {
        if case .bool(let v)? = activeSnapshot.values[key] { return v }
        if case .bool(let d)? = schema.specs[key]?.defaultValue { return d }
        return false
    }

    public func int(for key: String) -> Int {
        if case .int(let v)? = activeSnapshot.values[key] { return v }
        if case .int(let d)? = schema.specs[key]?.defaultValue { return d }
        return 0
    }

    public func double(for key: String) -> Double {
        if case .double(let v)? = activeSnapshot.values[key] { return v }
        if case .double(let d)? = schema.specs[key]?.defaultValue { return d }
        return 0.0
    }

    public func string(for key: String) -> String {
        if case .string(let v)? = activeSnapshot.values[key] { return v }
        if case .string(let d)? = schema.specs[key]?.defaultValue { return d }
        return ""
    }

    private static func isJSONBoolean(_ obj: Any) -> Bool {
        guard let num = obj as? NSNumber else { return false }
        return CFGetTypeID(num) == CFBooleanGetTypeID()
    }

    private static func jsonTypeName(_ obj: Any) -> String {
        if obj is NSNull { return "null" }
        if isJSONBoolean(obj) { return "bool" }
        if obj is NSNumber { return "number" }
        if obj is String { return "string" }
        if obj is [Any] { return "array" }
        if obj is [String: Any] { return "object" }
        return "unknown"
    }

    /// Parses and overlays a remote JSON payload onto defaults.
    /// Corrupt or structurally invalid payloads roll back atomically to `activeSnapshot`.
    @discardableResult
    public mutating func apply(jsonData: Data) -> ApplyReport {
        var diagnostics: [ConfigDiagnostic] = []

        let rootObj: Any
        do {
            rootObj = try JSONSerialization.jsonObject(with: jsonData, options: [])
        } catch {
            rejectedPayloadCount += 1
            return ApplyReport(
                accepted: false,
                activeRevision: activeSnapshot.revision,
                diagnostics: [.corruptPayload("malformed JSON")]
            )
        }

        guard let root = rootObj as? [String: Any],
              let rawValues = root["values"] as? [String: Any] else {
            rejectedPayloadCount += 1
            return ApplyReport(
                accepted: false,
                activeRevision: activeSnapshot.revision,
                diagnostics: [.corruptPayload("missing root object or 'values' dictionary")]
            )
        }

        let revision: Int
        if let revNum = root["revision"] as? NSNumber, !Self.isJSONBoolean(revNum) {
            revision = revNum.intValue
        } else {
            revision = activeSnapshot.revision + 1
        }

        // Start candidate from clean compile-time defaults so deleted remote keys revert cleanly.
        var candidate: [String: ConfigValue] = [:]
        for (k, spec) in schema.specs {
            candidate[k] = spec.defaultValue
        }

        // 1. Overlay values with clamping and per-key type validation
        for key in rawValues.keys.sorted() {
            let raw = rawValues[key]!
            guard let spec = schema.specs[key] else {
                diagnostics.append(.unknownKeyIgnored(key))
                continue
            }

            switch spec.constraint {
            case .bool:
                if Self.isJSONBoolean(raw), let num = raw as? NSNumber {
                    candidate[key] = .bool(num.boolValue)
                } else {
                    diagnostics.append(.typeMismatch(key: key, expected: "bool", actual: Self.jsonTypeName(raw)))
                }

            case .int(let lo, let hi):
                if !Self.isJSONBoolean(raw), let num = raw as? NSNumber {
                    let d = num.doubleValue
                    if d.isFinite && floor(d) == d {
                        let rawInt = num.intValue
                        let clamped = min(hi, max(lo, rawInt))
                        if clamped != rawInt {
                            diagnostics.append(.clampedInt(key: key, raw: rawInt, clamped: clamped))
                        }
                        candidate[key] = .int(clamped)
                    } else {
                        diagnostics.append(.typeMismatch(key: key, expected: "int", actual: "float"))
                    }
                } else {
                    diagnostics.append(.typeMismatch(key: key, expected: "int", actual: Self.jsonTypeName(raw)))
                }

            case .double(let lo, let hi):
                if !Self.isJSONBoolean(raw), let num = raw as? NSNumber {
                    let rawDouble = num.doubleValue
                    if rawDouble.isFinite {
                        let clamped = min(hi, max(lo, rawDouble))
                        if clamped != rawDouble {
                            diagnostics.append(.clampedDouble(key: key, raw: rawDouble, clamped: clamped))
                        }
                        candidate[key] = .double(clamped)
                    } else {
                        diagnostics.append(.typeMismatch(key: key, expected: "double", actual: "non-finite"))
                    }
                } else {
                    diagnostics.append(.typeMismatch(key: key, expected: "double", actual: Self.jsonTypeName(raw)))
                }

            case .string(let allowed):
                if let str = raw as? String {
                    if let set = allowed, !set.contains(str) {
                        diagnostics.append(.disallowedEnum(key: key, value: str))
                    } else {
                        candidate[key] = .string(str)
                    }
                } else {
                    diagnostics.append(.typeMismatch(key: key, expected: "string", actual: Self.jsonTypeName(raw)))
                }
            }
        }

        // 2. Apply SemVer gates `[min, maxExclusive)`
        if let rawGates = root["versionGates"] as? [String: Any] {
            for key in rawGates.keys.sorted() {
                guard let spec = schema.specs[key] else { continue }
                guard let gateDict = rawGates[key] as? [String: Any] else {
                    diagnostics.append(.invalidVersionGate(key: key))
                    continue
                }
                var minV: SemVer? = nil
                var maxV: SemVer? = nil
                var valid = true
                if let minStr = gateDict["min"] as? String {
                    if let parsed = SemVer(parsing: minStr) {
                        minV = parsed
                    } else {
                        valid = false
                    }
                }
                if let maxStr = gateDict["maxExclusive"] as? String {
                    if let parsed = SemVer(parsing: maxStr) {
                        maxV = parsed
                    } else {
                        valid = false
                    }
                }
                guard valid else {
                    diagnostics.append(.invalidVersionGate(key: key))
                    continue
                }
                let gate = VersionGate(minInclusive: minV, maxExclusive: maxV)
                if !gate.allows(appVersion) {
                    if case .bool = spec.constraint {
                        candidate[key] = .bool(false)
                    } else {
                        candidate[key] = spec.defaultValue
                    }
                    diagnostics.append(.gatedByAppVersion(key: key, appVersion: appVersion.description))
                }
            }
        }

        // 3. Apply kill-switches immediately (override both local defaults and remote values)
        if let rawKills = root["killSwitches"] as? [String: Any] {
            for key in rawKills.keys.sorted() {
                guard let spec = schema.specs[key] else { continue }
                if Self.isJSONBoolean(rawKills[key]!), let num = rawKills[key] as? NSNumber, num.boolValue {
                    if case .bool = spec.constraint {
                        candidate[key] = .bool(false)
                        diagnostics.append(.killSwitchTripped(key: key))
                    }
                }
            }
        }

        // Atomic commit
        activeSnapshot = ConfigSnapshot(revision: revision, values: candidate)
        appliedPayloadCount += 1
        return ApplyReport(accepted: true, activeRevision: revision, diagnostics: diagnostics)
    }
}
