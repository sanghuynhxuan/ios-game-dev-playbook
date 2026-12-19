import Foundation

/// Clamps finite values into `[lo, hi]` and substitutes `fallback` for NaN or +/-infinity.
private func sanitizeDouble(_ value: Double, lo: Double, hi: Double, fallback: Double, clamped: inout Int) -> Double {
    if !value.isFinite {
        clamped += 1
        return fallback
    }
    let c = min(hi, max(lo, value))
    if c != value {
        clamped += 1
    }
    return c
}

/// Snaps an arbitrary integer FPS cap to the closest supported mobile refresh target.
private func sanitizeFPSCap(_ fps: Int, clamped: inout Int) -> Int {
    let allowed = [30, 60, 120]
    if allowed.contains(fps) { return fps }
    clamped += 1
    if fps < 45 { return 30 }
    if fps < 90 { return 60 }
    return 120
}

public enum QualityTier: String, Codable, CaseIterable, Sendable {
    case low
    case medium
    case high
    case ultra
}

public enum ColorBlindMode: String, Codable, CaseIterable, Sendable {
    case none
    case protanopia
    case deuteranopia
    case tritanopia
}

public struct AudioSettings: Equatable, Codable, Sendable {
    public var masterVolume: Double
    public var musicVolume: Double
    public var sfxVolume: Double
    public var voiceVolume: Double

    public static let defaults = AudioSettings(
        masterVolume: 1.0,
        musicVolume: 0.75,
        sfxVolume: 0.90,
        voiceVolume: 1.0
    )

    public init(masterVolume: Double = 1.0, musicVolume: Double = 0.75, sfxVolume: Double = 0.90, voiceVolume: Double = 1.0) {
        self.masterVolume = masterVolume
        self.musicVolume = musicVolume
        self.sfxVolume = sfxVolume
        self.voiceVolume = voiceVolume
    }

    public mutating func sanitize(clampedCount: inout Int) {
        masterVolume = sanitizeDouble(masterVolume, lo: 0.0, hi: 1.0, fallback: Self.defaults.masterVolume, clamped: &clampedCount)
        musicVolume = sanitizeDouble(musicVolume, lo: 0.0, hi: 1.0, fallback: Self.defaults.musicVolume, clamped: &clampedCount)
        sfxVolume = sanitizeDouble(sfxVolume, lo: 0.0, hi: 1.0, fallback: Self.defaults.sfxVolume, clamped: &clampedCount)
        voiceVolume = sanitizeDouble(voiceVolume, lo: 0.0, hi: 1.0, fallback: Self.defaults.voiceVolume, clamped: &clampedCount)
    }
}

public struct GraphicsSettings: Equatable, Codable, Sendable {
    public var qualityTier: QualityTier
    public var fpsCap: Int
    public var reduceEffects: Bool

    public static let defaults = GraphicsSettings(qualityTier: .high, fpsCap: 60, reduceEffects: false)

    public init(qualityTier: QualityTier = .high, fpsCap: Int = 60, reduceEffects: Bool = false) {
        self.qualityTier = qualityTier
        self.fpsCap = fpsCap
        self.reduceEffects = reduceEffects
    }

    public mutating func sanitize(clampedCount: inout Int) {
        fpsCap = sanitizeFPSCap(fpsCap, clamped: &clampedCount)
    }
}

public struct ControlSettings: Equatable, Codable, Sendable {
    public var invertY: Bool
    public var lookSensitivity: Double
    public var leftHandedLayout: Bool
    public var deadzone: Double

    public static let defaults = ControlSettings(
        invertY: false,
        lookSensitivity: 1.0,
        leftHandedLayout: false,
        deadzone: 0.12
    )

    public init(invertY: Bool = false, lookSensitivity: Double = 1.0, leftHandedLayout: Bool = false, deadzone: Double = 0.12) {
        self.invertY = invertY
        self.lookSensitivity = lookSensitivity
        self.leftHandedLayout = leftHandedLayout
        self.deadzone = deadzone
    }

    public mutating func sanitize(clampedCount: inout Int) {
        lookSensitivity = sanitizeDouble(lookSensitivity, lo: 0.2, hi: 3.0, fallback: Self.defaults.lookSensitivity, clamped: &clampedCount)
        deadzone = sanitizeDouble(deadzone, lo: 0.02, hi: 0.35, fallback: Self.defaults.deadzone, clamped: &clampedCount)
    }
}

public struct AccessibilitySettings: Equatable, Codable, Sendable {
    public var reduceMotion: Bool
    public var colorBlindMode: ColorBlindMode
    public var textScale: Double

    public static let defaults = AccessibilitySettings(
        reduceMotion: false,
        colorBlindMode: .none,
        textScale: 1.0
    )

    public init(reduceMotion: Bool = false, colorBlindMode: ColorBlindMode = .none, textScale: Double = 1.0) {
        self.reduceMotion = reduceMotion
        self.colorBlindMode = colorBlindMode
        self.textScale = textScale
    }

    public mutating func sanitize(clampedCount: inout Int) {
        textScale = sanitizeDouble(textScale, lo: 1.0, hi: 2.0, fallback: Self.defaults.textScale, clamped: &clampedCount)
    }
}

/// Versioned root game settings container (current schema version = 2).
public struct GameSettings: Equatable, Codable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var audio: AudioSettings
    public var graphics: GraphicsSettings
    public var controls: ControlSettings
    public var accessibility: AccessibilitySettings

    public static let defaults = GameSettings(
        schemaVersion: currentSchemaVersion,
        audio: .defaults,
        graphics: .defaults,
        controls: .defaults,
        accessibility: .defaults
    )

    public init(
        schemaVersion: Int = GameSettings.currentSchemaVersion,
        audio: AudioSettings = .defaults,
        graphics: GraphicsSettings = .defaults,
        controls: ControlSettings = .defaults,
        accessibility: AccessibilitySettings = .defaults
    ) {
        self.schemaVersion = schemaVersion
        self.audio = audio
        self.graphics = graphics
        self.controls = controls
        self.accessibility = accessibility
    }

    @discardableResult
    public mutating func sanitize() -> Int {
        var clamped = 0
        schemaVersion = Self.currentSchemaVersion
        audio.sanitize(clampedCount: &clamped)
        graphics.sanitize(clampedCount: &clamped)
        controls.sanitize(clampedCount: &clamped)
        accessibility.sanitize(clampedCount: &clamped)
        return clamped
    }
}

/// Outcome metadata from loading persisted JSON settings.
public struct SettingsLoadReport: Equatable, Sendable {
    public let sourceVersion: Int
    public let migrated: Bool
    public let fellBackToDefaults: Bool
    public let clampedFields: Int
    public let unknownKeysIgnored: Int
}

/// Stateful settings manager providing dirty-flag tracking, v1->v2 migration, forward-compatible decode, and section resets.
public struct SettingsStore: Sendable {
    public private(set) var current: GameSettings
    public private(set) var isDirty: Bool = false
    public private(set) var saveCount: Int = 0

    public init(initial: GameSettings = .defaults) {
        var sanitized = initial
        sanitized.sanitize()
        self.current = sanitized
    }

    /// Applies a mutation, sanitizes ranges, and marks dirty ONLY if the resulting state changed.
    @discardableResult
    public mutating func update(_ mutate: (inout GameSettings) -> Void) -> Bool {
        var next = current
        mutate(&next)
        next.sanitize()
        if next != current {
            current = next
            isDirty = true
            return true
        }
        return false
    }

    /// Section-level and full resets to defaults (dirty flag flips only if the section changed).
    @discardableResult public mutating func resetAudio() -> Bool { update { $0.audio = .defaults } }
    @discardableResult public mutating func resetGraphics() -> Bool { update { $0.graphics = .defaults } }
    @discardableResult public mutating func resetControls() -> Bool { update { $0.controls = .defaults } }
    @discardableResult public mutating func resetAccessibility() -> Bool { update { $0.accessibility = .defaults } }
    @discardableResult public mutating func resetAll() -> Bool { update { $0 = .defaults } }

    /// Encodes deterministic sorted-key JSON for disk or cloud persistence.
    public func encodeJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(current)
    }

    /// Writes JSON through `writer` only when `isDirty` is true; clears `isDirty` on success.
    @discardableResult
    public mutating func saveIfDirty(using writer: (Data) throws -> Void) throws -> Bool {
        guard isDirty else { return false }
        let data = try encodeJSON()
        try writer(data)
        isDirty = false
        saveCount += 1
        return true
    }

    /// Loads JSON with v1->v2 schema migration, unknown-key tolerance, range clamping, and safe fallback on corrupt data.
    @discardableResult
    public mutating func loadJSON(_ data: Data) -> SettingsLoadReport {
        guard let rawObj = try? JSONSerialization.jsonObject(with: data, options: []),
              let root = rawObj as? [String: Any] else {
            current = .defaults
            isDirty = false
            return SettingsLoadReport(
                sourceVersion: 0,
                migrated: false,
                fellBackToDefaults: true,
                clampedFields: 0,
                unknownKeysIgnored: 0
            )
        }

        let version = intValue(root["schemaVersion"]) ?? 1
        var loaded = GameSettings.defaults
        var unknownKeys = 0
        var migrated = false

        let knownRootKeys: Set<String> = [
            "schemaVersion", "audio", "graphics", "controls", "accessibility",
            // Legacy v1 top-level keys
            "masterVolume", "musicVolume", "sfxVolume", "quality", "fpsCap",
            "invertY", "sensitivity", "reduceMotion"
        ]
        for key in root.keys where !knownRootKeys.contains(key) {
            unknownKeys += 1
        }

        if version <= 1 {
            // Schema v1 supported flat keys (and/or partial audio/controls tables without voiceVolume, deadzone, leftHandedLayout, or colorBlindMode).
            migrated = true
            let audioDict = root["audio"] as? [String: Any] ?? root
            if let v = doubleValue(audioDict["masterVolume"]) { loaded.audio.masterVolume = v }
            if let v = doubleValue(audioDict["musicVolume"]) { loaded.audio.musicVolume = v }
            if let v = doubleValue(audioDict["sfxVolume"]) { loaded.audio.sfxVolume = v }
            if let v = doubleValue(audioDict["voiceVolume"]) { loaded.audio.voiceVolume = v }

            let gfxDict = root["graphics"] as? [String: Any] ?? root
            if let s = (gfxDict["qualityTier"] as? String) ?? (gfxDict["quality"] as? String),
               let tier = QualityTier(rawValue: s) {
                loaded.graphics.qualityTier = tier
            }
            if let v = intValue(gfxDict["fpsCap"]) { loaded.graphics.fpsCap = v }
            if let b = boolValue(gfxDict["reduceEffects"]) { loaded.graphics.reduceEffects = b }

            let ctrlDict = root["controls"] as? [String: Any] ?? root
            if let b = boolValue(ctrlDict["invertY"]) { loaded.controls.invertY = b }
            if let v = doubleValue(ctrlDict["lookSensitivity"]) ?? doubleValue(ctrlDict["sensitivity"]) {
                loaded.controls.lookSensitivity = v
            }

            let a11yDict = root["accessibility"] as? [String: Any] ?? root
            if let b = boolValue(a11yDict["reduceMotion"]) { loaded.accessibility.reduceMotion = b }
        } else {
            // Schema v2 (and forward-compatible future v3+): parse every known field safely, ignoring unknown keys.
            if let audioDict = root["audio"] as? [String: Any] {
                unknownKeys += countUnknown(audioDict, known: ["masterVolume", "musicVolume", "sfxVolume", "voiceVolume"])
                if let v = doubleValue(audioDict["masterVolume"]) { loaded.audio.masterVolume = v }
                if let v = doubleValue(audioDict["musicVolume"]) { loaded.audio.musicVolume = v }
                if let v = doubleValue(audioDict["sfxVolume"]) { loaded.audio.sfxVolume = v }
                if let v = doubleValue(audioDict["voiceVolume"]) { loaded.audio.voiceVolume = v }
            }
            if let gfxDict = root["graphics"] as? [String: Any] {
                unknownKeys += countUnknown(gfxDict, known: ["qualityTier", "fpsCap", "reduceEffects"])
                if let s = gfxDict["qualityTier"] as? String, let tier = QualityTier(rawValue: s) {
                    loaded.graphics.qualityTier = tier
                }
                if let v = intValue(gfxDict["fpsCap"]) { loaded.graphics.fpsCap = v }
                if let b = boolValue(gfxDict["reduceEffects"]) { loaded.graphics.reduceEffects = b }
            }
            if let ctrlDict = root["controls"] as? [String: Any] {
                unknownKeys += countUnknown(ctrlDict, known: ["invertY", "lookSensitivity", "leftHandedLayout", "deadzone"])
                if let b = boolValue(ctrlDict["invertY"]) { loaded.controls.invertY = b }
                if let v = doubleValue(ctrlDict["lookSensitivity"]) { loaded.controls.lookSensitivity = v }
                if let b = boolValue(ctrlDict["leftHandedLayout"]) { loaded.controls.leftHandedLayout = b }
                if let v = doubleValue(ctrlDict["deadzone"]) { loaded.controls.deadzone = v }
            }
            if let a11yDict = root["accessibility"] as? [String: Any] {
                unknownKeys += countUnknown(a11yDict, known: ["reduceMotion", "colorBlindMode", "textScale"])
                if let b = boolValue(a11yDict["reduceMotion"]) { loaded.accessibility.reduceMotion = b }
                if let s = a11yDict["colorBlindMode"] as? String, let mode = ColorBlindMode(rawValue: s) {
                    loaded.accessibility.colorBlindMode = mode
                }
                if let v = doubleValue(a11yDict["textScale"]) { loaded.accessibility.textScale = v }
            }
        }

        let clamped = loaded.sanitize()
        current = loaded
        // Mark dirty if migration or sanitization modified the persisted representation so next save persists clean v2 JSON.
        isDirty = migrated || clamped > 0

        return SettingsLoadReport(
            sourceVersion: version,
            migrated: migrated,
            fellBackToDefaults: false,
            clampedFields: clamped,
            unknownKeysIgnored: unknownKeys
        )
    }

    // MARK: - Safe JSON value extractors

    private func countUnknown(_ dict: [String: Any], known: Set<String>) -> Int {
        dict.keys.reduce(0) { $0 + (known.contains($1) ? 0 : 1) }
    }

    private func doubleValue(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber {
            // Avoid treating JSON booleans as 0.0 / 1.0 numbers.
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.doubleValue
        }
        return nil
    }

    private func intValue(_ raw: Any?) -> Int? {
        if let n = raw as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.intValue
        }
        return nil
    }

    private func boolValue(_ raw: Any?) -> Bool? {
        if let n = raw as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() {
            return n.boolValue
        }
        return raw as? Bool
    }
}
