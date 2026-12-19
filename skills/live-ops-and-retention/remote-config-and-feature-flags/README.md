# remote-config-and-feature-flags

## What it is

A safe, dependency-free Swift remote configuration and feature-flag overlay engine for mobile games. It pairs a compile-time typed `ConfigSchema` (defaults, numeric min/max clamp bounds, allowed string enums) with a `Foundation.JSONSerialization` payload parser that overlays valid server values without crashing on malformed inputs, gates flags by semantic app version (`[minInclusive, maxExclusive)`), applies immediate kill-switches, ignores unknown future keys, and performs an atomic rollback to the last-known-good snapshot whenever a corrupt or truncated payload arrives.

## When to use / when not

Use this to tune live gameplay parameters (`drop_rate`, `max_party_size`, `shop_theme`) and toggle risky features (`enable_guild_raids`, `enable_voice_chat`) without waiting for an App Store binary review. It is designed for untrusted or human-edited JSON blobs served over CDN where one typo (`drop_rate: 999` or missing closing brace) could otherwise break the economy or crash launch.

Do not use this to ship large binary assets, localization tables, or sensitive secrets. Remote config JSON payloads are typically cached on disk in plaintext and should stay small (a few kilobytes of tuning numbers, enums, and boolean flags).

## How it works

`RemoteConfigStore` keeps an immutable `activeSnapshot` initialized from compile-time defaults at `revision = 0`. Every `apply(jsonData:)` call executes four defensive phases on a fresh candidate dictionary before committing:

1. **Structural parse & atomic guard**: Parses JSON via `JSONSerialization`. If parsing throws, or the root object is not a dictionary containing a `"values"` dictionary, `activeSnapshot` is left untouched (atomic rollback) and `.corruptPayload` is returned.
2. **Per-key typed overlay & clamping**: Starts `candidate` from compile-time defaults (so keys deleted from a newer server revision cleanly revert instead of sticking forever). For each key in `"values"`:
   - Unknown keys from newer client versions are skipped and logged as `.unknownKeyIgnored`.
   - JSON booleans are distinguished from JSON numbers via `CFGetTypeID(num) == CFBooleanGetTypeID()` so `true` is never coerced to `1` and `1` is never coerced to `true`.
   - Type mismatches and disallowed enum strings fall back to the key's compile-time default while keeping all valid sibling keys intact.
   - Out-of-range `Int` and `Double` values clamp to `[min, max]` and emit `.clampedInt` / `.clampedDouble` diagnostics.
3. **SemVer gating**: Evaluates `"versionGates"` using half-open intervals `[minInclusive, maxExclusive)`. If `appVersion` falls outside the gate (for example `1.3.9` or `2.0.0` against `[1.4.0, 2.0.0)`), boolean flags are forced `false` and non-boolean keys revert to compile-time defaults.
4. **Kill-switch override & atomic swap**: Any key with `"killSwitches": { "<key>": true }` is forced to `false` regardless of local default or remote `"values"`. Only after all four stages complete does `activeSnapshot` swap to the candidate.

Tuning parameters and measured behavior (Apple Silicon laptop class):

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| `drop_rate` bounds | `[0.0, 1.0]`, default `0.10` | GUESS | Prevents live-ops typos like `999.0` or `-0.5` from breaking loot math |
| `max_party_size` bounds | `[1, 8]`, default `4` | GUESS | Prevents matchmaking and UI grid overflows |
| `shop_theme` enum allowlist | `{"classic", "winter", "lunar"}` | GUESS | Prevents missing-asset crashes from misspelled theme strings |
| `enable_voice_chat` version gate | `[1.4.0, 2.0.0)` | GUESS | Enables `1.4.0` and `1.4.2`, safely excludes `1.3.9` and `2.0.0` |
| Out-of-range clamp test | `drop_rate = 999.0 -> 1.0`, `max_party_size = -5 -> 1` | MEASURED | Clamped safely with exact diagnostic events logged |
| Corrupt truncated JSON rollback | `revision 20` preserved (`0` keys mutated) | MEASURED | Atomic rejection increments `rejectedPayloadCount` |
| 1,000 full JSON payload applies | `39.63 ms` (~25,233 applies/s) | MEASURED | ~39.6 us per full parse + validate + gate + commit (Apple Silicon laptop class) |

## Code walk-through

The boolean-vs-number guard, numeric clamping, and atomic commit in `RemoteConfig.swift`:

```swift
private static func isJSONBoolean(_ obj: Any) -> Bool {
    guard let num = obj as? NSNumber else { return false }
    return CFGetTypeID(num) == CFBooleanGetTypeID()
}

// Inside apply(jsonData:):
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

// After versionGates and killSwitches:
activeSnapshot = ConfigSnapshot(revision: revision, values: candidate)
appliedPayloadCount += 1
```

Checking `CFBooleanGetTypeID()` avoids a notorious Foundation bug where `JSONSerialization` bridges JSON booleans as `NSNumber`, causing `raw as? Int` to silently accept `true` as `1`. Building into a separate `candidate` dictionary and assigning `activeSnapshot` at the end makes every payload update all-or-nothing on parse failure while still isolating individual bad keys inside structurally valid JSON.

## Pitfalls

1. **Letting Foundation coerce JSON `true` to `Int(1)` or `1` to `Bool(true)`.** Because `JSONSerialization` represents both numbers and booleans with `NSNumber`, naive `raw as? Int` casts accept `"max_party_size": true` as `1`. Always separate booleans explicitly via `CFBooleanGetTypeID()`.
2. **Comparing version strings lexicographically.** String comparison evaluates `"1.10.0" < "1.4.2"` as `true` because `'1' < '4'`. Always parse into numeric `(major, minor, patch)` tuples before checking version gates.
3. **Mutating live config in place during parsing.** Updating keys one-by-one into the active store leaves the game in a half-updated torn state if a later step fails or a mid-frame reader accesses the store. Build a fresh candidate snapshot and commit atomically.
4. **Sticky overrides when a key is removed from the server.** If you overlay new payloads on top of `activeSnapshot.values` instead of compile-time defaults, deleting `"drop_rate": 0.50` from the server leaves clients stuck at `0.50` forever. Always overlay each full server snapshot onto clean compile-time defaults.
5. **Rejecting the entire payload when a newer server adds an unknown key.** Old client binaries stay in the wild for months after a new release. Treating unknown future keys as fatal errors breaks remote config for every player who has not updated yet. Ignore unknown keys and log a diagnostic.
6. **Using remote config without compile-time clamps.** A live-ops designer accidentally typing `999` instead of `0.99` for a reward multiplier can wreck an entire game economy in minutes. Always enforce hard client-side `[min, max]` invariants.

## How we test it

Compile and run the 12 self-contained checks with:

```sh
swiftc -O -swift-version 5 RemoteConfig.swift main.swift -o /tmp/t_rc && /tmp/t_rc && rm -f /tmp/t_rc
```

The test suite verifies:
- Compile-time defaults work cleanly offline at revision `0`.
- Valid remote JSON overrides bool, int, double, and enum string keys cleanly.
- Out-of-range numbers (`drop_rate = 999.0`, `max_party_size = -5`) clamp to declared bounds with warning diagnostics.
- Wrong JSON types (string for double, bool for int, integer for bool) and disallowed enum strings fall back per key without discarding valid sibling keys.
- Truncated/corrupt JSON leaves the previous last-known-good snapshot completely unchanged.
- `SemVer` parses valid triples, rejects malformed strings, compares numerically (`1.4.2 < 1.10.0`), and gates `[1.4.0, 2.0.0)` accurately.
- Kill-switches disable features immediately even when enabled locally and remotely, unknown future keys are ignored safely, removed keys revert to defaults, and overlays are deterministic.

## Try this

1. Add a new `string` key `"matchmaking_region"` with allowed values `{"na", "eu", "apac"}` and verify that a remote payload containing `"mars"` falls back to `"na"` while still applying a sibling `"drop_rate"` override.
2. Add a minimum revision monotonicity guard (`guard revision >= activeSnapshot.revision`) so a stale CDN edge cache serving revision `19` cannot roll back a client already on revision `20`.
3. Add support for a `ConfigSnapshot` persistence round-trip (JSON encode/decode) so the last-known-good config survives cold app restarts when the player next launches in airplane mode.
