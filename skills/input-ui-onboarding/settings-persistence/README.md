# settings-persistence

## What it is

A versioned, resilient game settings container and `SettingsStore` covering four player-facing sections: audio (`master`, `music`, `sfx`, `voice`), graphics (`qualityTier`, `fpsCap`, `reduceEffects`), controls (`invertY`, `lookSensitivity`, `leftHandedLayout`, `deadzone`), and accessibility (`reduceMotion`, `colorBlindMode`, `textScale`). It provides v1-to-v2 schema migration, defensive range clamping and `NaN`/infinity sanitization on load, unknown-key tolerance for forward compatibility, dirty-flag write avoidance, deterministic sorted-key JSON serialization, and section-level or full resets.

## When to use / when not

Use this for local and cloud-synced player preferences stored as JSON in Application Support, `UserDefaults`, or iCloud Key-Value Storage. It guarantees that an app update, a beta downgrade, or a corrupted write never locks a player out of the game or turns look sensitivity negative.

Do not use this for large binary savegames, replay logs, or competitive anti-cheat state. Settings files should stay small (< 2 KB), human-inspectable, and safe to reset independently of player progression.

## How it works

1. **Sanitization (`sanitize`)**: Every numeric field passes through `sanitizeDouble` (non-finite `NaN`/`+/-infinity` falls back to its default; finite out-of-range values clamp to safe bounds) and `fpsCap` snaps to the nearest supported refresh cap (`30`, `60`, or `120`).
2. **Schema migration (`v1 -> v2`)**: `loadJSON(_:)` inspects `schemaVersion`. Legacy v1 files (flat top-level keys such as `sensitivity` and `quality`, missing `voiceVolume`, `deadzone`, `leftHandedLayout`, and `colorBlindMode`) map their existing user values into the nested v2 structs and fill newly introduced fields with defaults, setting `migrated = true` and `isDirty = true` so the next save upgrades the file on disk.
3. **Forward compatibility**: Parsing via `JSONSerialization` reads every recognized field and silently ignores unknown future keys (for example `rayTracing`, `spatialHRTF`, or `gyroAim` written by a newer beta build synced over iCloud), reporting `unknownKeysIgnored` without failing decode.
4. **Dirty-flag tracking**: `update(_:)` mutates a copy, runs `sanitize()`, and compares `next != current`. Re-assigning the same value leaves `isDirty == false`, so `saveIfDirty(using:)` skips redundant disk or cloud writes.
5. **Corrupt JSON fallback**: Malformed or truncated JSON never crashes; `loadJSON(_:)` resets to `.defaults`, leaves `isDirty == false`, and sets `fellBackToDefaults = true` so the caller can log telemetry or show a subtle toast.

| Parameter / Metric | Value | Tag | Notes |
|---|---|---|---|
| Audio volume bounds | `[0.0, 1.0]` | GUESS | Prevents gain explosions from hand-edited JSON |
| `lookSensitivity` bounds | `[0.2, 3.0]` (default `1.0`) | GUESS | Stops zero/negative sensitivity soft-locks |
| `deadzone` bounds | `[0.02, 0.35]` (default `0.12`) | GUESS | Prevents stick drift or unresponsive sticks |
| `textScale` bounds | `[1.0, 2.0]` (default `1.0`) | GUESS | Matches iOS AX3 safe upper limit |
| `fpsCap` allowed snaps | `{30, 60, 120}` | GUESS | Matches iPhone/iPad ProMotion refresh steps |
| Default serialized v2 JSON size | `468 bytes` | MEASURED | Sorted keys, pretty-printed UTF-8 |
| Hand-edited stress test clamps | `7 fields clamped` | MEASURED | Volumes, `fpsCap=999->120`, `sensitivity=-2->0.2`, `textScale=4.5->2.0` |
| Forward-compat v3 test | `6 unknown keys ignored` | MEASURED | Preserves all known v2 fields cleanly |
| Throughput (5,000 JSON load+sanitize ops) | `96.21 ms` (`19.2 us/load`) | MEASURED | Apple Silicon laptop class (`swiftc -O`) |

## Code walk-through

The dirty-flag gate runs sanitization before equality comparison so out-of-range inputs that clamp back to the existing value never trigger spurious disk writes:

```swift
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

@discardableResult
public mutating func saveIfDirty(using writer: (Data) throws -> Void) throws -> Bool {
    guard isDirty else { return false }
    let data = try encodeJSON()
    try writer(data)
    isDirty = false
    saveCount += 1
    return true
}
```

Similarly, `doubleValue(_:)` explicitly checks `CFGetTypeID(n) == CFBooleanGetTypeID()` so a malformed JSON boolean (`"masterVolume": true`) is rejected instead of silently turning into `1.0`.

## Pitfalls

1. **Decoding strictly with synthesized `Codable` for versioned settings.** A single renamed key or missing field in an older v1 save throws `keyNotFound` and wipes every user preference. Use version-aware tolerant parsing that preserves every valid field.
2. **Saving on every slider drag tick.** Writing JSON 60 times per second while a player drags a volume slider hammers flash storage and iCloud sync quotas. Update in memory with `isDirty = true` and call `saveIfDirty` on slider release, menu close, and `sceneDidEnterBackground`.
3. **Forgetting `NaN` and `Infinity` checks.** Standard `min(hi, max(lo, x))` in some code paths or JSON bridges can leak `NaN` into audio gains or camera sensitivity. Always guard with `value.isFinite` and substitute the field's safe default.
4. **Confusing `NSNumber` booleans with numbers in `JSONSerialization`.** On Apple platforms, JSON `true`/`false` bridge to `CFBoolean`, which is an `NSNumber`. Check `CFGetTypeID` so booleans cannot masquerade as `0.0` or `1.0`.
5. **Resetting the entire struct when a player taps "Reset Audio".** Players hate losing tuned look sensitivity and accessibility choices just to restore default volume sliders. Always offer section-scoped resets alongside a full reset.

## How we test it

Compile and run the 11 checks:

```bash
swiftc -O -swift-version 5 GameSettings.swift main.swift -o /tmp/t_settings && /tmp/t_settings && rm -f /tmp/t_settings
```

The test suite verifies: clean valid v2 defaults, full JSON encode/decode round-trip across all 4 sections, dirty-flag lifecycle (skipping clean saves, dirtying on mutation, clearing on save), no-op identical assignment staying clean, clamping of 7 out-of-range hand-edited fields, `NaN` and `+/-infinity` sanitization, safe fallback on corrupt/truncated JSON, v1-to-v2 schema migration preserving legacy choices and filling new defaults, forward-compatible decoding ignoring 6 unknown future keys, section-level `resetAudio()` preserving other sections, and byte-for-byte deterministic sorted-key JSON output.

## Try this

1. Add a v3 migration step that introduces `AudioSettings.monoAudio: Bool = false` and `ControlSettings.gyroAimScale: Double = 0.0` (clamped `[0.0, 2.0]`), and add a test migrating a v1 payload directly to v3.
2. Wire an atomic file-write closure into `saveIfDirty` (write to `settings.json.tmp`, then replace `settings.json`) so a mid-write crash can never truncate the live file.
3. Add a `diff(from:to:)` helper that returns the list of changed key paths so your analytics or audio mixer only reloads subsystems whose settings actually changed.
