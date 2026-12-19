# analytics-event-schema

## What it is

A dependency-free Swift telemetry validation and offline batching pipeline for mobile games. It enforces strict `snake_case` naming (`^[a-z][a-z0-9_]{1,39}$`), typed parameter schemas (required vs optional fields, numeric ranges, string enums, max lengths), pre-queue PII and secret scanning (emails, phone-like digit runs, bearer/API token prefixes), deterministic per-user/per-event sampling, and a bounded offline queue with `maxBatchCount` / `maxBatchAgeSeconds` flush triggers plus a priority-preserving ring-drop overflow policy.

## When to use / when not

Use this at the client boundary of any live-ops game before events hit disk or third-party analytics SDKs. A single typo like `"LevelComplete"` or a string `"12"` sent where the warehouse expects `int` can silently poison retention funnels and revenue dashboards for an entire app release.

Do not use this as a replacement for server-side authoritative revenue accounting or crash reporting. Receipt verification and financial ledgers still belong on your backend, and crash dumps need a signal-safe watchdog rather than a JSON event queue.

## How it works

Every call to `track(eventName:userId:timestamp:params:)` runs through five deterministic stages in order:

1. **Naming gate**: Rejects any event or parameter key that fails `^[a-z][a-z0-9_]{1,39}$` using ASCII byte checks (no spaces, uppercase letters, hyphens, or leading digits).
2. **Typed schema check**: Looks up `EventSchema` in `SchemaRegistry`, rejects unknown parameters and missing required fields, enforces exact Swift `ParamValue` types (`.int`, `.double`, `.bool`, `.string`), checks finite min/max bounds, and verifies string enum allowlists and max lengths.
3. **PII and secret scan**: Runs regex checks on every string value for emails, 10-15 digit phone patterns, and token prefixes (`Bearer `, `sk_live_`, `pk_live_`, `ghp_`, `tok_live_`, `xoxb-`, `eyJ...`). Depending on `PIIPolicy`, the event is either rejected outright (`.reject`) or scrubbed in place to `[REDACTED_EMAIL]` / `[REDACTED_PHONE]` / `[REDACTED_SECRET_TOKEN]` (`.redact`).
4. **Deterministic user sampling**: Computes a 64-bit FNV-1a hash + SplitMix64 finalizer over `"\(salt):\(eventName):\(userId)"`, maps the top 53 bits to `[0.0, 1.0)`, and compares against `sampleRate`. Hashing `(eventName, userId)` instead of rolling a per-event RNG keeps the same player consistently in or out for a given event type so per-player session funnels remain intact. Events marked `.critical` always sample at 100%.
5. **Bounded offline buffer**: Appends accepted events to an in-memory/disk-backed FIFO buffer capped at `maxBufferCapacity`. Flush triggers fire when `buffer.count >= maxBatchCount` or `now - oldest.timestamp >= maxBatchAgeSeconds`. When full, the pipeline evicts the oldest `.normal` event first so `.critical` events (such as `iap_purchase`) survive long offline sessions.

Tuning parameters and measured behavior (Apple Silicon laptop class):

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| `maxBatchCount` | `20` events | GUESS | Good balance between HTTP overhead and memory footprint on cellular networks |
| `maxBatchAgeSeconds` | `30.0` s | GUESS | Keeps near-real-time dashboards fresh during short mobile sessions |
| `maxBufferCapacity` | `64` (demo) / `1000` (prod) | GUESS | Bounds disk/RAM usage during airplane mode; tune to ~1-2 MB serialized |
| `combat_tick` sample rate | `0.10` (10%) | GUESS | Cuts high-frequency combat volume by 90% while preserving player-level cohorts |
| 10% sampling over 10,000 users | `10.12%` (1,012 users) | MEASURED | +0.12% deviation from target; 100% sticky across repeated events per user |
| Critical `iap_purchase` over 2,000 users | `2,000 / 2,000` (100%) | MEASURED | Critical priority overrides low sample rates; 0 dropped on normal overflow |
| 10,000 validated + PII-scanned events | `72.61 ms` (~137,730 events/s) | MEASURED | ~7.3 us per event with `.redact` policy and batch flushing (Apple Silicon laptop class) |

## Code walk-through

The core sampling hash and priority-preserving overflow guard in `AnalyticsEventSchema.swift`:

```swift
public func unitUniform(salt: String, eventName: String, userId: String) -> Double {
    let h = stableHash64("\(salt):\(eventName):\(userId)")
    let top53 = h >> 11
    return Double(top53) * (1.0 / Double(UInt64(1) << 53))
}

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

// Inside track(...), after schema + PII validation and sampling:
if buffer.count >= config.maxBufferCapacity {
    if let oldestNormalIdx = buffer.firstIndex(where: { $0.priority == .normal }) {
        buffer.remove(at: oldestNormalIdx)
        stats.droppedNormalOnOverflow += 1
    } else if schema.priority == .critical {
        buffer.removeFirst()
        stats.droppedCriticalOnOverflow += 1
    } else {
        stats.droppedNormalOnOverflow += 1
        return .droppedDueToQuota
    }
}
```

Separating the hash domain by `eventName` means a player sampled out of `combat_tick` can still be sampled into another telemetry stream independently, while staying sticky across every `combat_tick` they emit. On overflow, scanning for the oldest `.normal` item guarantees that an offline binge of gameplay events never evicts a pending `.critical` purchase receipt event.

## Pitfalls

1. **Per-event random sampling breaks funnels.** Rolling `Double.random(in: 0..<1) < 0.1` on every call drops 90% of steps inside a single player's session, making completion rates meaningless. Always hash `(salt, eventName, userId)` so an entire user cohort is consistently in or out.
2. **Allowing arbitrary free-text parameters without PII scanning.** Player chat snippets, custom guild names, or error stack strings routinely leak emails, phone numbers, or auth headers into analytics warehouses, creating privacy compliance liabilities. Scan every string before it enters the queue.
3. **High-cardinality IDs in enum fields.** Putting raw match UUIDs or timestamps into a parameter meant for low-cardinality grouping (like `difficulty` or `sku_id`) explodes dashboard index cardinality. Enforce explicit `allowedValues` sets on categorical strings.
4. **Naive FIFO ring drop evicting purchase events.** When a player plays offline on a flight and hits the queue limit, blindly dropping index `0` wipes out the `iap_purchase` or `tutorial_complete` event from the start of the session. Always evict `.normal` events before touching `.critical` entries.
5. **Silent type coercion across releases.** Sending `level_id: "12"` in v1.2 when v1.1 sent `level_id: 12` splits warehouse columns or breaks SQL casts. Reject mismatched types at the client boundary during QA instead of letting them reach production.
6. **Using wall-clock `Date()` inside queue logic.** Passing `timestamp` and `now` explicitly into `track` and `flushIfNeeded` makes max-age triggers deterministic and immune to clock jumps or flaky unit tests.

## How we test it

Compile and run the 12 self-contained checks with:

```sh
swiftc -O -swift-version 5 AnalyticsEventSchema.swift main.swift -o /tmp/t_analytics && /tmp/t_analytics && rm -f /tmp/t_analytics
```

The test suite verifies:
- Valid events pass schema validation and enter the buffer with exact typed values.
- Invalid `snake_case` event and parameter names (`LevelComplete`, spaces, hyphens, leading digits, >40 chars) are rejected.
- Missing required parameters, wrong parameter types, out-of-range numbers, and disallowed enum strings are rejected with exact diagnostic reasons.
- Emails, phone-like digit runs, and secret token prefixes (`Bearer ...`, `sk_live_...`) are rejected under `.reject` and scrubbed under `.redact`.
- `.critical` purchase events are never sampled out across 2,000 users even if configured with a low sample rate.
- 10% deterministic user sampling is 100% sticky per user and lands within +/-1.5% of target across 10,000 synthetic users.
- Batch flush triggers fire cleanly on both `maxBatchCount` and `maxBatchAgeSeconds`, overflow drops oldest `.normal` events while keeping `.critical` events, and full replays are bit-identical.

## Try this

1. Add a new `string` enum value `"boss_rush"` to `level_complete.difficulty`, register a `guild_chat_sent` event with `sampleRate: 0.25`, and verify that 10,000 users sample within +/-1.5% of 25%.
2. Switch `PipelineConfig.piiPolicy` from `.reject` to `.redact` and feed a string containing both an email and a phone number in one field; confirm both patterns are scrubbed in a single pass.
3. Add a byte-budget cap (for example, `maxBufferBytes: 8192`) alongside `maxBufferCapacity` so oversized optional string notes trigger the same `.normal`-first ring eviction before hitting disk quota.
