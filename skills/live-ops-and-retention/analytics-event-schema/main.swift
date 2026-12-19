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

func makeGameRegistry() -> SchemaRegistry {
    var registry = SchemaRegistry()
    try! registry.register(EventSchema(
        name: "level_complete",
        priority: .normal,
        sampleRate: 1.0,
        params: [
            ParamSpec(name: "level_id", rule: .int(min: 1, max: 500), required: true),
            ParamSpec(name: "clear_seconds", rule: .double(min: 0.5, max: 3600.0), required: true),
            ParamSpec(name: "used_boost", rule: .bool, required: true),
            ParamSpec(name: "difficulty", rule: .string(allowedValues: ["easy", "normal", "hard"], maxLength: 16), required: true),
            ParamSpec(name: "player_note", rule: .string(allowedValues: nil, maxLength: 120), required: false),
        ]
    ))
    try! registry.register(EventSchema(
        name: "combat_tick",
        priority: .normal,
        sampleRate: 0.10,
        params: [
            ParamSpec(name: "damage_dealt", rule: .int(min: 0, max: 100_000), required: true),
            ParamSpec(name: "crit", rule: .bool, required: true),
        ]
    ))
    try! registry.register(EventSchema(
        name: "iap_purchase",
        priority: .critical,
        sampleRate: 0.01, // Critical priority must override this to 1.0
        params: [
            ParamSpec(name: "sku_id", rule: .string(allowedValues: ["gem_pack_small", "gem_pack_large", "season_pass"], maxLength: 32), required: true),
            ParamSpec(name: "price_usd", rule: .double(min: 0.99, max: 199.99), required: true),
        ]
    ))
    return registry
}

// 1. Valid event passes schema and enters queue with exact typed params
do {
    var pipe = AnalyticsPipeline(registry: makeGameRegistry())
    let outcome = pipe.track(
        eventName: "level_complete",
        userId: "u_1001",
        timestamp: 10.0,
        params: [
            "level_id": .int(12),
            "clear_seconds": .double(47.25),
            "used_boost": .bool(false),
            "difficulty": .string("hard"),
        ]
    )
    check(
        outcome == .queued(sequenceId: 1, redactedParams: 0) && pipe.buffer.count == 1 && pipe.buffer[0].params["level_id"] == .int(12),
        "valid event passes schema and enters queue"
    )
}

// 2. camelCase, spaces, hyphens, or leading digits in event/param names rejected
do {
    var pipe = AnalyticsPipeline(registry: makeGameRegistry())
    let badNames = ["LevelComplete", "level complete", "level-complete", "1_level", "a", String(repeating: "a", count: 41)]
    let allBadRejected = badNames.allSatisfy { name in
        pipe.track(eventName: name, userId: "u_1", timestamp: 1.0, params: [:]) == .rejected(.invalidEventName(name))
    }
    let badParamOutcome = pipe.track(
        eventName: "level_complete",
        userId: "u_1",
        timestamp: 2.0,
        params: ["LevelId": .int(1)]
    )
    check(
        allBadRejected && badParamOutcome == .rejected(.invalidParamName("LevelId")),
        "invalid snake_case event and parameter names are rejected"
    )
}

// 3. Missing required parameter rejected
do {
    var pipe = AnalyticsPipeline(registry: makeGameRegistry())
    let outcome = pipe.track(
        eventName: "level_complete",
        userId: "u_2",
        timestamp: 3.0,
        params: [
            "level_id": .int(4),
            "used_boost": .bool(true),
            "difficulty": .string("normal"),
        ]
    )
    check(outcome == .rejected(.missingRequiredParam("clear_seconds")), "missing required parameter rejected")
}

// 4. Wrong parameter type rejected
do {
    var pipe = AnalyticsPipeline(registry: makeGameRegistry())
    let outcome = pipe.track(
        eventName: "level_complete",
        userId: "u_3",
        timestamp: 4.0,
        params: [
            "level_id": .string("12"),
            "clear_seconds": .double(30.0),
            "used_boost": .bool(false),
            "difficulty": .string("easy"),
        ]
    )
    check(
        outcome == .rejected(.typeMismatch(param: "level_id", expected: "int", actual: "string")),
        "wrong parameter type rejected"
    )
}

// 5. Out-of-range numeric param and disallowed enum rejected
do {
    var pipe = AnalyticsPipeline(registry: makeGameRegistry())
    let outOfRangeInt = pipe.track(
        eventName: "level_complete",
        userId: "u_4",
        timestamp: 5.0,
        params: [
            "level_id": .int(999),
            "clear_seconds": .double(30.0),
            "used_boost": .bool(false),
            "difficulty": .string("easy"),
        ]
    )
    let outOfRangeDouble = pipe.track(
        eventName: "level_complete",
        userId: "u_4",
        timestamp: 5.1,
        params: [
            "level_id": .int(5),
            "clear_seconds": .double(-2.0),
            "used_boost": .bool(false),
            "difficulty": .string("easy"),
        ]
    )
    let badEnum = pipe.track(
        eventName: "level_complete",
        userId: "u_4",
        timestamp: 5.2,
        params: [
            "level_id": .int(5),
            "clear_seconds": .double(30.0),
            "used_boost": .bool(false),
            "difficulty": .string("nightmare"),
        ]
    )
    check(
        outOfRangeInt == .rejected(.numericOutOfRange(param: "level_id")) &&
        outOfRangeDouble == .rejected(.numericOutOfRange(param: "clear_seconds")) &&
        badEnum == .rejected(.disallowedStringValue(param: "difficulty", value: "nightmare")),
        "out-of-range numeric params and disallowed enum values rejected"
    )
}

// 6. PII email rejected under .reject policy and scrubbed under .redact policy
do {
    let reg = makeGameRegistry()
    var rejectPipe = AnalyticsPipeline(registry: reg, config: PipelineConfig(piiPolicy: .reject))
    var redactPipe = AnalyticsPipeline(registry: reg, config: PipelineConfig(piiPolicy: .redact))

    let params: [String: ParamValue] = [
        "level_id": .int(2),
        "clear_seconds": .double(25.0),
        "used_boost": .bool(false),
        "difficulty": .string("normal"),
        "player_note": .string("contact player42@example.org for guild"),
    ]

    let r1 = rejectPipe.track(eventName: "level_complete", userId: "u_5", timestamp: 6.0, params: params)
    let r2 = redactPipe.track(eventName: "level_complete", userId: "u_5", timestamp: 6.0, params: params)

    let scrubbedNote: String
    if case .string(let s)? = redactPipe.buffer.first?.params["player_note"] {
        scrubbedNote = s
    } else {
        scrubbedNote = ""
    }

    check(
        r1 == .rejected(.piiDetected(param: "player_note", kinds: [.email])) &&
        r2 == .queued(sequenceId: 1, redactedParams: 1) &&
        scrubbedNote == "contact [REDACTED_EMAIL] for guild",
        "PII email rejected or redacted cleanly based on policy"
    )
}

// 7. Phone numbers and secret token prefixes detected and redacted
do {
    var redactPipe = AnalyticsPipeline(registry: makeGameRegistry(), config: PipelineConfig(piiPolicy: .redact))
    let rPhone = redactPipe.track(
        eventName: "level_complete",
        userId: "u_6",
        timestamp: 7.0,
        params: [
            "level_id": .int(3),
            "clear_seconds": .double(19.0),
            "used_boost": .bool(true),
            "difficulty": .string("easy"),
            "player_note": .string("call +1 (415) 555-0199 now"),
        ]
    )
    let rToken = redactPipe.track(
        eventName: "level_complete",
        userId: "u_6",
        timestamp: 7.5,
        params: [
            "level_id": .int(3),
            "clear_seconds": .double(19.0),
            "used_boost": .bool(true),
            "difficulty": .string("easy"),
            "player_note": .string("header Bearer abcdef123456789 and sk_live_987654321"),
        ]
    )
    let notePhone: String = {
        if case .string(let s)? = redactPipe.buffer.first?.params["player_note"] { return s }
        return ""
    }()
    let noteToken: String = {
        if case .string(let s)? = redactPipe.buffer.last?.params["player_note"] { return s }
        return ""
    }()
    check(
        rPhone == .queued(sequenceId: 1, redactedParams: 1) &&
        rToken == .queued(sequenceId: 2, redactedParams: 1) &&
        notePhone.contains("[REDACTED_PHONE]") &&
        !notePhone.contains("555-0199") &&
        noteToken.contains("[REDACTED_SECRET_TOKEN]") &&
        !noteToken.contains("sk_live_"),
        "phone-like digit runs and secret token prefixes redacted"
    )
}

// 8. Critical 100% purchase event is never sampled out
do {
    var pipe = AnalyticsPipeline(
        registry: makeGameRegistry(),
        config: PipelineConfig(maxBatchCount: 5000, maxBufferCapacity: 5000)
    )
    var accepted = 0
    for i in 0..<2000 {
        let out = pipe.track(
            eventName: "iap_purchase",
            userId: "buyer_\(i)",
            timestamp: Double(i),
            params: ["sku_id": .string("gem_pack_small"), "price_usd": .double(4.99)]
        )
        if case .queued = out { accepted += 1 }
    }
    check(accepted == 2000 && pipe.stats.sampledOutCount == 0, "critical purchase events never sampled out")
}

// 9. 10% deterministic user sampling keeps user sticky and lands within +/-1.5% over 10k users
var measuredSamplePct = 0.0
do {
    var pipe = AnalyticsPipeline(
        registry: makeGameRegistry(),
        config: PipelineConfig(maxBatchCount: 20_000, maxBufferCapacity: 20_000)
    )
    var sampledUsers = 0
    var stickyOk = true
    for i in 0..<10_000 {
        let uid = "player_\(i)"
        let o1 = pipe.track(eventName: "combat_tick", userId: uid, timestamp: Double(i), params: ["damage_dealt": .int(120), "crit": .bool(false)])
        let o2 = pipe.track(eventName: "combat_tick", userId: uid, timestamp: Double(i) + 0.1, params: ["damage_dealt": .int(140), "crit": .bool(true)])
        let in1 = (o1 != .sampledOut)
        let in2 = (o2 != .sampledOut)
        if in1 != in2 { stickyOk = false }
        if in1 { sampledUsers += 1 }
    }
    measuredSamplePct = Double(sampledUsers) / 100.0
    check(
        stickyOk && abs(measuredSamplePct - 10.0) <= 1.5,
        "10% deterministic sampling sticky per user and within +/-1.5% over 10k users (got \(String(format: "%.2f", measuredSamplePct))%)"
    )
}

// 10. Batch flushes at maxCount and at maxAge
do {
    var pipe = AnalyticsPipeline(
        registry: makeGameRegistry(),
        config: PipelineConfig(maxBatchCount: 4, maxBatchAgeSeconds: 15.0, maxBufferCapacity: 32)
    )
    for i in 0..<3 {
        pipe.track(
            eventName: "level_complete",
            userId: "u_batch",
            timestamp: 100.0 + Double(i),
            params: ["level_id": .int(i + 1), "clear_seconds": .double(20.0), "used_boost": .bool(false), "difficulty": .string("normal")]
        )
    }
    let noTriggerYet = pipe.pendingFlushTrigger(now: 110.0) == nil
    let ageTrigger = pipe.pendingFlushTrigger(now: 115.0) == .maxAge
    let ageFlushed = pipe.flushIfNeeded(now: 115.0)

    for i in 0..<4 {
        pipe.track(
            eventName: "level_complete",
            userId: "u_batch",
            timestamp: 200.0 + Double(i),
            params: ["level_id": .int(i + 1), "clear_seconds": .double(20.0), "used_boost": .bool(false), "difficulty": .string("normal")]
        )
    }
    let countTrigger = pipe.pendingFlushTrigger(now: 204.0) == .maxCount
    let countFlushed = pipe.flushIfNeeded(now: 204.0)

    check(
        noTriggerYet && ageTrigger && ageFlushed.count == 3 && countTrigger && countFlushed.count == 4 && pipe.buffer.isEmpty,
        "batch flush triggers fire accurately on maxAge and maxCount"
    )
}

// 11. Overflow drops oldest non-critical events while preserving critical purchases
do {
    var pipe = AnalyticsPipeline(
        registry: makeGameRegistry(),
        config: PipelineConfig(maxBatchCount: 10, maxBatchAgeSeconds: 60.0, maxBufferCapacity: 5)
    )
    // Enqueue 1 critical purchase at seq 1, then 6 normal events -> quota is 5
    pipe.track(eventName: "iap_purchase", userId: "whale_1", timestamp: 1.0, params: ["sku_id": .string("season_pass"), "price_usd": .double(9.99)])
    for i in 1...6 {
        pipe.track(
            eventName: "level_complete",
            userId: "u_\(i)",
            timestamp: Double(i + 1),
            params: ["level_id": .int(i), "clear_seconds": .double(15.0), "used_boost": .bool(false), "difficulty": .string("easy")]
        )
    }
    let hasCritical = pipe.buffer.contains { $0.name == "iap_purchase" && $0.sequenceId == 1 }
    let remainingLevels = pipe.buffer.compactMap { ev -> Int? in
        if case .int(let lvl)? = ev.params["level_id"] { return lvl }
        return nil
    }
    check(
        pipe.buffer.count == 5 &&
        hasCritical &&
        remainingLevels == [3, 4, 5, 6] &&
        pipe.stats.droppedNormalOnOverflow == 2 &&
        pipe.stats.droppedCriticalOnOverflow == 0,
        "overflow ring-drop evicts oldest non-critical events and preserves critical purchases"
    )
}

// 12. Determinism across two independent pipeline runs + throughput benchmark
var benchEventsPerSec = 0.0
var benchMs = 0.0
do {
    func runReplay() -> ([QueuedEvent], PipelineStats) {
        var pipe = AnalyticsPipeline(
            registry: makeGameRegistry(),
            config: PipelineConfig(piiPolicy: .redact, maxBatchCount: 25, maxBatchAgeSeconds: 30.0, maxBufferCapacity: 64)
        )
        var allFlushed: [QueuedEvent] = []
        for i in 0..<200 {
            let t = Double(i) * 0.5
            pipe.track(eventName: "combat_tick", userId: "u_\(i % 40)", timestamp: t, params: ["damage_dealt": .int(50 + i), "crit": .bool(i % 5 == 0)])
            if i % 10 == 0 {
                pipe.track(
                    eventName: "level_complete",
                    userId: "u_\(i % 40)",
                    timestamp: t + 0.1,
                    params: [
                        "level_id": .int((i % 20) + 1),
                        "clear_seconds": .double(32.5),
                        "used_boost": .bool(false),
                        "difficulty": .string("normal"),
                        "player_note": .string(i % 20 == 0 ? "mail me at test@example.com" : "clean_run"),
                    ]
                )
            }
            allFlushed.append(contentsOf: pipe.flushIfNeeded(now: t + 0.2))
        }
        allFlushed.append(contentsOf: pipe.flushIfNeeded(now: 500.0, force: true))
        return (allFlushed, pipe.stats)
    }

    let (batchA, statsA) = runReplay()
    let (batchB, statsB) = runReplay()
    check(batchA == batchB && statsA == statsB && !batchA.isEmpty, "pipeline replay is bit-identical across runs")

    // Measure validation + sampling + queuing throughput for 10,000 events
    var benchPipe = AnalyticsPipeline(
        registry: makeGameRegistry(),
        config: PipelineConfig(piiPolicy: .redact, maxBatchCount: 50, maxBatchAgeSeconds: 30.0, maxBufferCapacity: 128)
    )
    let t0 = ProcessInfo.processInfo.systemUptime
    for i in 0..<10_000 {
        benchPipe.track(
            eventName: "level_complete",
            userId: "bench_\(i % 500)",
            timestamp: Double(i) * 0.01,
            params: [
                "level_id": .int((i % 100) + 1),
                "clear_seconds": .double(28.4),
                "used_boost": .bool(i % 3 == 0),
                "difficulty": .string("normal"),
                "player_note": .string("cleared_stage_fast"),
            ]
        )
        _ = benchPipe.flushIfNeeded(now: Double(i) * 0.01)
    }
    let dt = max(1e-6, ProcessInfo.processInfo.systemUptime - t0)
    benchMs = dt * 1000.0
    benchEventsPerSec = 10_000.0 / dt
}

print(String(
    format: "metrics: sample_10pct_over_10k=%.2f%% bench_10k_events=%.2fms (%.0f events/s)",
    measuredSamplePct, benchMs, benchEventsPerSec
))
print("checks: \(passedChecks) passed, \(failedChecks) failed")
if failedChecks > 0 {
    exit(1)
}
print("all checks PASS")
