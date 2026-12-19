import Foundation

var passedChecks = 0
var failedChecks = 0

func check(_ condition: Bool, _ message: String) {
    if condition {
        passedChecks += 1
    } else {
        failedChecks += 1
        print("FAIL: \(message)")
    }
}

func makeGameSchema() -> ConfigSchema {
    ConfigSchema([
        ConfigKeySpec(key: "drop_rate", defaultValue: .double(0.10), constraint: .double(min: 0.0, max: 1.0)),
        ConfigKeySpec(key: "max_party_size", defaultValue: .int(4), constraint: .int(min: 1, max: 8)),
        ConfigKeySpec(key: "shop_theme", defaultValue: .string("classic"), constraint: .string(allowed: ["classic", "winter", "lunar"])),
        ConfigKeySpec(key: "enable_guild_raids", defaultValue: .bool(true), constraint: .bool),
        ConfigKeySpec(key: "enable_voice_chat", defaultValue: .bool(false), constraint: .bool),
    ])
}

// 1. Clean compile-time defaults work offline with zero network payload
do {
    let store = RemoteConfigStore(schema: makeGameSchema(), appVersion: SemVer(major: 1, minor: 4, patch: 2))
    check(
        store.double(for: "drop_rate") == 0.10 &&
        store.int(for: "max_party_size") == 4 &&
        store.string(for: "shop_theme") == "classic" &&
        store.bool(for: "enable_guild_raids") == true &&
        store.bool(for: "enable_voice_chat") == false &&
        store.activeSnapshot.revision == 0,
        "compile-time defaults work cleanly offline"
    )
}

// 2. Valid remote JSON overrides matching keys cleanly
do {
    var store = RemoteConfigStore(schema: makeGameSchema(), appVersion: SemVer(major: 1, minor: 4, patch: 2))
    let payload = """
    {
      "revision": 12,
      "values": {
        "drop_rate": 0.25,
        "max_party_size": 6,
        "shop_theme": "winter",
        "enable_voice_chat": true
      }
    }
    """.data(using: .utf8)!
    let report = store.apply(jsonData: payload)
    check(
        report.accepted &&
        report.diagnostics.isEmpty &&
        report.activeRevision == 12 &&
        store.double(for: "drop_rate") == 0.25 &&
        store.int(for: "max_party_size") == 6 &&
        store.string(for: "shop_theme") == "winter" &&
        store.bool(for: "enable_voice_chat") == true,
        "valid remote JSON cleanly overrides matching keys"
    )
}

// 3. Out-of-range numeric values clamp safely to declared bounds and record warnings
do {
    var store = RemoteConfigStore(schema: makeGameSchema(), appVersion: SemVer(major: 1, minor: 4, patch: 2))
    let payload = """
    {
      "revision": 13,
      "values": {
        "drop_rate": 999.0,
        "max_party_size": -5
      }
    }
    """.data(using: .utf8)!
    let report = store.apply(jsonData: payload)
    check(
        report.accepted &&
        store.double(for: "drop_rate") == 1.0 &&
        store.int(for: "max_party_size") == 1 &&
        report.diagnostics.contains(.clampedDouble(key: "drop_rate", raw: 999.0, clamped: 1.0)) &&
        report.diagnostics.contains(.clampedInt(key: "max_party_size", raw: -5, clamped: 1)),
        "out-of-range numeric values clamp safely and emit warnings"
    )
}

// 4. Wrong JSON types fall back to defaults without discarding valid sibling keys
do {
    var store = RemoteConfigStore(schema: makeGameSchema(), appVersion: SemVer(major: 1, minor: 4, patch: 2))
    let payload = """
    {
      "revision": 14,
      "values": {
        "drop_rate": "super_high",
        "max_party_size": true,
        "enable_voice_chat": 1,
        "shop_theme": "lunar"
      }
    }
    """.data(using: .utf8)!
    let report = store.apply(jsonData: payload)
    check(
        report.accepted &&
        store.double(for: "drop_rate") == 0.10 &&
        store.int(for: "max_party_size") == 4 &&
        store.bool(for: "enable_voice_chat") == false &&
        store.string(for: "shop_theme") == "lunar" &&
        report.diagnostics.count == 3,
        "wrong JSON types fall back per key without discarding valid sibling keys"
    )
}

// 5. Disallowed string enum falls back to default and records diagnostic
do {
    var store = RemoteConfigStore(schema: makeGameSchema(), appVersion: SemVer(major: 1, minor: 4, patch: 2))
    let payload = """
    {
      "revision": 15,
      "values": {
        "shop_theme": "neon_typo"
      }
    }
    """.data(using: .utf8)!
    let report = store.apply(jsonData: payload)
    check(
        report.accepted &&
        store.string(for: "shop_theme") == "classic" &&
        report.diagnostics == [.disallowedEnum(key: "shop_theme", value: "neon_typo")],
        "disallowed enum string falls back to compile-time default"
    )
}

// 6. Corrupt or truncated JSON retains last-known-good config atomically
do {
    var store = RemoteConfigStore(schema: makeGameSchema(), appVersion: SemVer(major: 1, minor: 4, patch: 2))
    let good = """
    { "revision": 20, "values": { "drop_rate": 0.35, "shop_theme": "winter" } }
    """.data(using: .utf8)!
    let rGood = store.apply(jsonData: good)
    let beforeBad = store.activeSnapshot

    let truncated = "{ \"revision\": 21, \"values\": { \"drop_rate\": 0.99".data(using: .utf8)!
    let rBad = store.apply(jsonData: truncated)

    check(
        rGood.accepted &&
        !rBad.accepted &&
        store.activeSnapshot == beforeBad &&
        store.activeSnapshot.revision == 20 &&
        store.double(for: "drop_rate") == 0.35 &&
        store.rejectedPayloadCount == 1,
        "corrupt truncated JSON keeps last-known-good snapshot untouched"
    )
}

// 7. SemVer parsing and ordering
do {
    let v139 = SemVer(parsing: "1.3.9")
    let v140 = SemVer(parsing: "1.4.0")
    let v142 = SemVer(parsing: "1.4.2")
    let v1100 = SemVer(parsing: "1.10.0")
    let v200 = SemVer(parsing: "2.0.0")
    let invalid = [SemVer(parsing: "1.4"), SemVer(parsing: "1.4.2.0"), SemVer(parsing: "1.-2.0"), SemVer(parsing: "v1.4.2")]
    check(
        v139 != nil && v140 != nil && v142 != nil && v1100 != nil && v200 != nil &&
        v139! < v140! && v140! < v142! && v142! < v1100! && v1100! < v200! &&
        invalid.allSatisfy({ $0 == nil }),
        "SemVer parses valid triples, rejects malformed strings, and compares numerically"
    )
}

// 8. SemVer gating enables flag for 1.4.0 & 1.4.2 inside [1.4.0, 2.0.0) and disables for 1.3.9 & 2.0.0
do {
    let payload = """
    {
      "revision": 30,
      "values": {
        "enable_voice_chat": true
      },
      "versionGates": {
        "enable_voice_chat": { "min": "1.4.0", "maxExclusive": "2.0.0" }
      }
    }
    """.data(using: .utf8)!

    func evalFor(_ ver: String) -> Bool {
        var s = RemoteConfigStore(schema: makeGameSchema(), appVersion: SemVer(parsing: ver)!)
        _ = s.apply(jsonData: payload)
        return s.bool(for: "enable_voice_chat")
    }

    check(
        evalFor("1.3.9") == false &&
        evalFor("1.4.0") == true &&
        evalFor("1.4.2") == true &&
        evalFor("2.0.0") == false,
        "SemVer gate [1.4.0, 2.0.0) enables 1.4.0/1.4.2 and disables 1.3.9/2.0.0"
    )
}

// 9. Kill-switch disables feature immediately even if previously enabled locally and remotely
do {
    var store = RemoteConfigStore(schema: makeGameSchema(), appVersion: SemVer(major: 1, minor: 4, patch: 2))
    let enablePayload = """
    { "revision": 40, "values": { "enable_guild_raids": true, "enable_voice_chat": true } }
    """.data(using: .utf8)!
    _ = store.apply(jsonData: enablePayload)
    let wasEnabled = store.bool(for: "enable_guild_raids") && store.bool(for: "enable_voice_chat")

    let killPayload = """
    {
      "revision": 41,
      "values": { "enable_guild_raids": true, "enable_voice_chat": true },
      "killSwitches": { "enable_guild_raids": true }
    }
    """.data(using: .utf8)!
    let r = store.apply(jsonData: killPayload)
    check(
        wasEnabled &&
        r.accepted &&
        store.bool(for: "enable_guild_raids") == false &&
        store.bool(for: "enable_voice_chat") == true &&
        r.diagnostics.contains(.killSwitchTripped(key: "enable_guild_raids")),
        "kill-switch overrides enabled feature flag immediately"
    )
}

// 10. Unknown future keys from newer server payloads are ignored safely
do {
    var store = RemoteConfigStore(schema: makeGameSchema(), appVersion: SemVer(major: 1, minor: 4, patch: 2))
    let payload = """
    {
      "revision": 50,
      "values": {
        "drop_rate": 0.20,
        "future_pet_system_v3": { "slots": 5 },
        "future_flag": true
      }
    }
    """.data(using: .utf8)!
    let r = store.apply(jsonData: payload)
    check(
        r.accepted &&
        store.double(for: "drop_rate") == 0.20 &&
        r.diagnostics.contains(.unknownKeyIgnored("future_pet_system_v3")) &&
        r.diagnostics.contains(.unknownKeyIgnored("future_flag")),
        "unknown future keys ignored safely without breaking known keys"
    )
}

// 11. Removing a key in a newer server revision reverts that key cleanly to compile-time default
do {
    var store = RemoteConfigStore(schema: makeGameSchema(), appVersion: SemVer(major: 1, minor: 4, patch: 2))
    _ = store.apply(jsonData: """
    { "revision": 60, "values": { "drop_rate": 0.50, "max_party_size": 8 } }
    """.data(using: .utf8)!)
    _ = store.apply(jsonData: """
    { "revision": 61, "values": { "max_party_size": 6 } }
    """.data(using: .utf8)!)
    check(
        store.double(for: "drop_rate") == 0.10 && store.int(for: "max_party_size") == 6,
        "removed remote keys revert cleanly to compile-time defaults"
    )
}

// 12. Determinism + throughput benchmark on 1,000 payload applies
var benchMs = 0.0
var benchPerSec = 0.0
do {
    let payload = """
    {
      "revision": 77,
      "values": {
        "drop_rate": 12.5,
        "max_party_size": 6,
        "shop_theme": "winter",
        "enable_guild_raids": true,
        "enable_voice_chat": true,
        "future_banner_id": "summer_2027"
      },
      "versionGates": {
        "enable_voice_chat": { "min": "1.4.0", "maxExclusive": "2.0.0" }
      },
      "killSwitches": {
        "enable_guild_raids": true
      }
    }
    """.data(using: .utf8)!

    func runOnce() -> (ConfigSnapshot, ApplyReport) {
        var s = RemoteConfigStore(schema: makeGameSchema(), appVersion: SemVer(major: 1, minor: 4, patch: 2))
        let rep = s.apply(jsonData: payload)
        return (s.activeSnapshot, rep)
    }

    let (snapA, repA) = runOnce()
    let (snapB, repB) = runOnce()
    check(snapA == snapB && repA == repB, "config overlay and diagnostics are deterministic")

    var benchStore = RemoteConfigStore(schema: makeGameSchema(), appVersion: SemVer(major: 1, minor: 4, patch: 2))
    let t0 = ProcessInfo.processInfo.systemUptime
    for _ in 0..<1_000 {
        _ = benchStore.apply(jsonData: payload)
    }
    let dt = max(1e-6, ProcessInfo.processInfo.systemUptime - t0)
    benchMs = dt * 1000.0
    benchPerSec = 1_000.0 / dt
}

print(String(format: "metrics: bench_1k_applies=%.2fms (%.0f applies/s)", benchMs, benchPerSec))
print("checks: \(passedChecks) passed, \(failedChecks) failed")
if failedChecks > 0 {
    exit(1)
}
print("all checks PASS")
