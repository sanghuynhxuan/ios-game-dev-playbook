import Foundation

var passed = 0
var failed = 0

func check(_ condition: Bool, _ label: String) {
    if condition {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL: \(label)\n", stderr)
    }
}

// 1. Default values are valid, schema v2, and start clean (not dirty)
do {
    let store = SettingsStore()
    check(!store.isDirty && store.current.schemaVersion == 2 &&
          store.current.audio.masterVolume == 1.0 &&
          store.current.graphics.fpsCap == 60 &&
          store.current.controls.lookSensitivity == 1.0 &&
          store.current.accessibility.textScale == 1.0,
          "default settings start clean with valid v2 values")
}

// 2. JSON round-trip preserves every field identically
do {
    var store = SettingsStore()
    store.update { s in
        s.audio.masterVolume = 0.85
        s.audio.musicVolume = 0.40
        s.audio.sfxVolume = 0.70
        s.audio.voiceVolume = 0.95
        s.graphics.qualityTier = .ultra
        s.graphics.fpsCap = 120
        s.graphics.reduceEffects = true
        s.controls.invertY = true
        s.controls.lookSensitivity = 1.75
        s.controls.leftHandedLayout = true
        s.controls.deadzone = 0.18
        s.accessibility.reduceMotion = true
        s.accessibility.colorBlindMode = .deuteranopia
        s.accessibility.textScale = 1.5
    }
    let jsonData = (try? store.encodeJSON()) ?? Data()
    var reloaded = SettingsStore()
    let report = reloaded.loadJSON(jsonData)
    check(!report.fellBackToDefaults && report.clampedFields == 0 && reloaded.current == store.current,
          "JSON encode/decode round-trip preserves every field across all 4 sections")
}

// 3. Dirty flag lifecycle: starts false, turns true on real change, clears on save
do {
    var store = SettingsStore()
    var savedBytes = 0
    let skippedClean = (try? store.saveIfDirty { savedBytes += $0.count }) ?? true
    store.update { $0.audio.musicVolume = 0.5 }
    let becameDirty = store.isDirty
    let didSave = (try? store.saveIfDirty { savedBytes += $0.count }) ?? false
    check(!skippedClean && becameDirty && didSave && !store.isDirty && store.saveCount == 1 && savedBytes > 50,
          "dirty flag skips clean saves, triggers write on mutation, and resets after save")
}

// 4. Identical value assignment does not mark store dirty
do {
    var store = SettingsStore()
    let currentMusic = store.current.audio.musicVolume
    let changed = store.update { $0.audio.musicVolume = currentMusic }
    check(!changed && !store.isDirty,
          "assigning identical value leaves store clean and avoids redundant disk writes")
}

// 5. Out-of-range values clamp safely on load (volume=5.0, sensitivity=-2.0, fpsCap=999, textScale=4.5)
do {
    let handEdited = """
    {
      "schemaVersion": 2,
      "audio": { "masterVolume": 5.0, "musicVolume": -0.4, "sfxVolume": 0.8, "voiceVolume": 1.2 },
      "graphics": { "qualityTier": "high", "fpsCap": 999, "reduceEffects": false },
      "controls": { "invertY": false, "lookSensitivity": -2.0, "leftHandedLayout": false, "deadzone": 0.9 },
      "accessibility": { "reduceMotion": false, "colorBlindMode": "none", "textScale": 4.5 }
    }
    """.data(using: .utf8)!
    var store = SettingsStore()
    let report = store.loadJSON(handEdited)
    let c = store.current
    check(!report.fellBackToDefaults && report.clampedFields == 7 &&
          c.audio.masterVolume == 1.0 && c.audio.musicVolume == 0.0 && c.audio.voiceVolume == 1.0 &&
          c.graphics.fpsCap == 120 && c.controls.lookSensitivity == 0.2 &&
          c.controls.deadzone == 0.35 && c.accessibility.textScale == 2.0,
          "hand-edited out-of-range JSON values clamp into safe bounds (clampedFields=\(report.clampedFields))")
}

// 6. NaN runtime mutation clamps safely to defaults without poisoning state
do {
    var store = SettingsStore()
    store.update { s in
        s.audio.masterVolume = Double.nan
        s.controls.lookSensitivity = Double.infinity
        s.accessibility.textScale = -Double.infinity
    }
    check(store.current.audio.masterVolume == 1.0 &&
          store.current.controls.lookSensitivity == 1.0 &&
          store.current.accessibility.textScale == 1.0,
          "non-finite NaN/infinity values sanitize cleanly back to defaults")
}

// 7. Corrupt / truncated JSON falls back cleanly to defaults without crashing
do {
    let corrupt = "{ \"schemaVersion\": 2, \"audio\": { \"masterVolume\": NaN".data(using: .utf8)!
    var store = SettingsStore()
    store.update { $0.audio.masterVolume = 0.2 }
    let report = store.loadJSON(corrupt)
    check(report.fellBackToDefaults && store.current == .defaults && !store.isDirty,
          "corrupt JSON falls back safely to defaults with zero crash")
}

// 8. Schema v1 JSON migrates cleanly to v2 preserving user values and filling new v2 defaults
do {
    let v1JSON = """
    {
      "schemaVersion": 1,
      "masterVolume": 0.6,
      "musicVolume": 0.3,
      "sfxVolume": 0.8,
      "quality": "medium",
      "fpsCap": 30,
      "invertY": true,
      "sensitivity": 1.4,
      "reduceMotion": true
    }
    """.data(using: .utf8)!
    var store = SettingsStore()
    let report = store.loadJSON(v1JSON)
    let c = store.current
    check(report.sourceVersion == 1 && report.migrated && store.isDirty &&
          c.schemaVersion == 2 &&
          abs(c.audio.masterVolume - 0.6) < 1e-9 &&
          abs(c.audio.musicVolume - 0.3) < 1e-9 &&
          abs(c.audio.voiceVolume - AudioSettings.defaults.voiceVolume) < 1e-9 &&
          c.graphics.qualityTier == .medium && c.graphics.fpsCap == 30 &&
          c.controls.invertY == true && abs(c.controls.lookSensitivity - 1.4) < 1e-9 &&
          c.controls.leftHandedLayout == false &&
          c.accessibility.reduceMotion == true && c.accessibility.colorBlindMode == .none,
          "v1 flat JSON migrates cleanly to v2 while preserving legacy preferences and filling new defaults")
}

// 9. Unknown future JSON keys do not break decoding (forward compatibility)
do {
    let futureJSON = """
    {
      "schemaVersion": 3,
      "cloudSyncTag": "beta-2027",
      "audio": { "masterVolume": 0.7, "spatialHRTF": true },
      "graphics": { "qualityTier": "ultra", "fpsCap": 120, "rayTracing": true },
      "controls": { "invertY": false, "lookSensitivity": 1.25, "gyroAim": 0.5 },
      "accessibility": { "reduceMotion": true, "colorBlindMode": "protanopia", "textScale": 1.4, "monoAudio": true },
      "experimental": { "aiCoach": true }
    }
    """.data(using: .utf8)!
    var store = SettingsStore()
    let report = store.loadJSON(futureJSON)
    check(!report.fellBackToDefaults && report.unknownKeysIgnored == 6 &&
          abs(store.current.audio.masterVolume - 0.7) < 1e-9 &&
          store.current.graphics.qualityTier == .ultra &&
          store.current.accessibility.colorBlindMode == .protanopia,
          "forward-compatible decode ignores 6 unknown future keys while reading all known settings")
}

// 10. Section-level reset (resetAudio) restores only audio while preserving controls/graphics/accessibility
do {
    var store = SettingsStore()
    store.update { s in
        s.audio.masterVolume = 0.25
        s.audio.sfxVolume = 0.10
        s.controls.invertY = true
        s.controls.lookSensitivity = 2.2
        s.accessibility.reduceMotion = true
    }
    _ = try? store.saveIfDirty { _ in }
    let didReset = store.resetAudio()
    check(didReset && store.isDirty &&
          store.current.audio == .defaults &&
          store.current.controls.invertY == true &&
          abs(store.current.controls.lookSensitivity - 2.2) < 1e-9 &&
          store.current.accessibility.reduceMotion == true,
          "resetAudio restores only audio defaults without disturbing controls or accessibility")
}

// 11. Determinism: encoded JSON bytes are identical across independent runs
do {
    var s1 = SettingsStore()
    var s2 = SettingsStore()
    s1.update { $0.audio.musicVolume = 0.42; $0.accessibility.colorBlindMode = .tritanopia }
    s2.update { $0.audio.musicVolume = 0.42; $0.accessibility.colorBlindMode = .tritanopia }
    let d1 = try? s1.encodeJSON()
    let d2 = try? s2.encodeJSON()
    check(d1 != nil && d1 == d2, "sorted-key JSON serialization is byte-for-byte deterministic")
}

// Benchmark for README
do {
    let sampleStore = SettingsStore()
    let sampleJSON = (try? sampleStore.encodeJSON()) ?? Data()
    let start = ProcessInfo.processInfo.systemUptime
    let iterations = 5_000
    var loaded = SettingsStore()
    for _ in 0..<iterations {
        _ = loaded.loadJSON(sampleJSON)
    }
    let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000.0
    print(String(format: "benchmark: %d JSON load+sanitize ops in %.2f ms (payload=%d bytes)",
                 iterations, ms, sampleJSON.count))
}

print("checks: \(passed) passed, \(failed) failed")
if failed > 0 {
    exit(1)
}
print("all checks PASS")
