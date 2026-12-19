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

// 1. Ring buffer preserves exact chronological order up to capacity
do {
    var ring = BreadcrumbRingBuffer(capacity: 5)
    for i in 1...5 {
        ring.push(timestamp: Double(i), category: .gameplay, message: "ev_\(i)", payload: Double(i * 10))
    }
    let msgs = ring.orderedEntries().map(\.message)
    check(
        ring.count == 5 && ring.totalWritten == 5 && msgs == ["ev_1", "ev_2", "ev_3", "ev_4", "ev_5"],
        "ring buffer preserves chronological order up to capacity"
    )
}

// 2. Pushing past capacity overwrites oldest cleanly with constant count
do {
    var ring = BreadcrumbRingBuffer(capacity: 4)
    for i in 1...10 {
        ring.push(timestamp: Double(i), category: .scene, message: "step_\(i)", payload: Double(i))
    }
    let entries = ring.orderedEntries()
    let msgs = entries.map(\.message)
    let timestamps = entries.map(\.timestamp)
    check(
        ring.count == 4 &&
        ring.totalWritten == 10 &&
        msgs == ["step_7", "step_8", "step_9", "step_10"] &&
        timestamps == [7.0, 8.0, 9.0, 10.0],
        "ring buffer overwrites oldest cleanly past capacity with constant count"
    )
}

// 3. Normal 16.6 ms (60 Hz) heartbeats remain .healthy with 0 hitches and 0 reports
do {
    var wd = HangWatchdog(startTime: 0.0)
    var reports: [HangReport] = []
    let dt = 1.0 / 60.0
    var t = 0.0
    for frame in 1...600 {
        t = Double(frame) * dt
        wd.recordHeartbeat(now: t)
        if frame % 6 == 0 { // Watchdog ticks every 100 ms
            if let rep = wd.tickWatchdog(now: t + 0.005) {
                reports.append(rep)
            }
        }
    }
    check(
        wd.state == .healthy && wd.hitchCount == 0 && wd.softHangCount == 0 && wd.fatalHangCount == 0 && reports.isEmpty,
        "normal 16.6ms heartbeats stay .healthy with zero hitches or hang reports"
    )
}

// 4. 80 ms stall records .hitch counter without triggering .softHang
do {
    var wd = HangWatchdog(startTime: 10.0)
    wd.recordHeartbeat(now: 10.016)
    // Watchdog observes 65 ms since heartbeat -> transient .hitch, no report
    let midReport = wd.tickWatchdog(now: 10.081)
    let sawHitchState = (wd.state == .hitch)
    // Main thread recovers at +80 ms
    wd.recordHeartbeat(now: 10.096)
    check(
        midReport == nil &&
        sawHitchState &&
        wd.hitchCount == 1 &&
        wd.softHangCount == 0 &&
        wd.state == .healthy,
        "80ms stall records hitch counter without triggering hang"
    )
}

// 5. 2.5 s stall transitions to .softHang and captures snapshot exactly once
do {
    var wd = HangWatchdog(
        config: WatchdogConfig(hitchThreshold: 0.050, softHangThreshold: 2.0, fatalHangThreshold: 5.0, breadcrumbCapacity: 8),
        initialContext: GameContext(scene: "dungeon_floor_3", level: 7, qualityTier: .high, memoryMB: 612, thermalState: .fair),
        startTime: 0.0
    )
    wd.addBreadcrumb(timestamp: 0.5, category: .scene, message: "enter_dungeon_3", payload: 3.0)
    wd.addBreadcrumb(timestamp: 1.0, category: .gameplay, message: "spawn_boss_wave", payload: 12.0)
    wd.recordHeartbeat(now: 1.0)

    let rBefore = wd.tickWatchdog(now: 2.9) // 1.9s -> still .hitch
    let rFirst = wd.tickWatchdog(now: 3.5)  // 2.5s -> .softHang captured
    let rDup = wd.tickWatchdog(now: 4.0)    // 3.0s -> already captured, no duplicate

    check(
        rBefore == nil &&
        rFirst != nil &&
        rFirst?.severity == .softHang &&
        rFirst?.breadcrumbs.count == 2 &&
        rDup == nil &&
        wd.state == .softHang &&
        wd.softHangCount == 1,
        "2.5s stall transitions to .softHang and captures snapshot once"
    )
}

// 6. Heartbeat recovery resets .softHang back to .healthy and logs recovery breadcrumb
do {
    var wd = HangWatchdog(startTime: 0.0)
    wd.recordHeartbeat(now: 1.0)
    let r1 = wd.tickWatchdog(now: 3.5) // 2.5s stall -> .softHang
    wd.recordHeartbeat(now: 3.6)       // main thread unblocks
    let afterRecover = wd.state
    let hasRecoverCrumb = wd.breadcrumbs.orderedEntries().contains { $0.message == "recovered_from_soft_hang" }
    // Verify a subsequent stall can still be detected cleanly
    let r2 = wd.tickWatchdog(now: 6.0) // 2.4s new stall
    check(
        r1?.severity == .softHang &&
        afterRecover == .healthy &&
        hasRecoverCrumb &&
        r2?.severity == .softHang &&
        wd.softHangCount == 2,
        "heartbeat recovery resets .softHang back to .healthy"
    )
}

// 7. 5.5 s stall transitions to .fatalHang with full breadcrumb trail and scene context
var capturedFatalReport: HangReport?
do {
    var wd = HangWatchdog(
        config: WatchdogConfig(hitchThreshold: 0.050, softHangThreshold: 2.0, fatalHangThreshold: 5.0, breadcrumbCapacity: 6),
        initialContext: GameContext(scene: "boss_arena", level: 18, qualityTier: .ultra, memoryMB: 1180, thermalState: .serious),
        startTime: 0.0
    )
    wd.addBreadcrumb(timestamp: 1.0, category: .scene, message: "load_boss_arena", payload: 18.0)
    wd.addBreadcrumb(timestamp: 1.5, category: .audio, message: "stream_boss_theme", payload: 1.0)
    wd.addBreadcrumb(timestamp: 2.0, category: .gameplay, message: "compile_shader_pso", payload: 42.0)
    wd.recordHeartbeat(now: 2.0)

    let soft = wd.tickWatchdog(now: 4.5)  // +2.5s -> .softHang
    let fatal = wd.tickWatchdog(now: 7.5) // +5.5s -> .fatalHang
    let fatalDup = wd.tickWatchdog(now: 8.5) // no duplicate fatal
    capturedFatalReport = fatal

    check(
        soft?.severity == .softHang &&
        fatal != nil &&
        fatal?.severity == .fatalHang &&
        fatalDup == nil &&
        wd.state == .fatalHang &&
        fatal?.context.scene == "boss_arena" &&
        fatal?.context.memoryMB == 1180 &&
        fatal?.breadcrumbs.map(\.message) == ["load_boss_arena", "stream_boss_theme", "compile_shader_pso"],
        "5.5s stall transitions to .fatalHang with full breadcrumb trail and live context"
    )
}

// 8. Backgrounding for 30 s followed by foreground resume triggers ZERO false-positive hangs
do {
    var wd = HangWatchdog(startTime: 1.0)
    wd.recordHeartbeat(now: 1.016)
    wd.setLifecycle(.backgrounded, now: 1.020)

    var falseReports = 0
    for sec in 2...31 {
        if wd.tickWatchdog(now: Double(sec)) != nil {
            falseReports += 1
        }
    }
    // Resume foreground after 30 s away
    wd.setLifecycle(.active, now: 31.020)
    let rAfterResume = wd.tickWatchdog(now: 31.030)
    wd.recordHeartbeat(now: 31.036)

    check(
        falseReports == 0 &&
        rAfterResume == nil &&
        wd.state == .healthy &&
        wd.hitchCount == 0 &&
        wd.softHangCount == 0 &&
        wd.fatalHangCount == 0,
        "30s backgrounding + foreground resume triggers zero false-positive hangs"
    )
}

// 9. Debugger pause for 15 s triggers ZERO false-positive hangs
do {
    var wd = HangWatchdog(startTime: 0.0)
    wd.recordHeartbeat(now: 5.0)
    wd.setLifecycle(.debuggerPaused, now: 5.01)
    let rDuringBreak = wd.tickWatchdog(now: 20.01)
    wd.setLifecycle(.active, now: 20.02)
    wd.recordHeartbeat(now: 20.036)
    check(
        rDuringBreak == nil && wd.state == .healthy && wd.softHangCount == 0 && wd.fatalHangCount == 0,
        "15s debugger pause triggers zero false-positive hangs"
    )
}

// 10. Snapshot JSON and text serialization contain scene, metrics, and last N breadcrumbs in exact order
do {
    let rep = capturedFatalReport!
    let text = rep.serializeText()
    let jsonStr = rep.serializeJSON()
    let parsed = try? JSONSerialization.jsonObject(with: jsonStr.data(using: .utf8)!, options: []) as? [String: Any]
    let ctx = parsed?["context"] as? [String: Any]
    let crumbs = parsed?["breadcrumbs"] as? [[String: Any]]
    let crumbNames = crumbs?.compactMap { $0["message"] as? String } ?? []

    let idx1 = text.range(of: "load_boss_arena")?.lowerBound
    let idx2 = text.range(of: "stream_boss_theme")?.lowerBound
    let idx3 = text.range(of: "compile_shader_pso")?.lowerBound
    let orderedInText = (idx1 != nil && idx2 != nil && idx3 != nil && idx1! < idx2! && idx2! < idx3!)

    check(
        text.contains("scene=boss_arena") &&
        text.contains("severity=fatalHang") &&
        orderedInText &&
        (ctx?["scene"] as? String) == "boss_arena" &&
        (ctx?["thermalState"] as? String) == "serious" &&
        (ctx?["memoryMB"] as? Int) == 1180 &&
        crumbNames == ["load_boss_arena", "stream_boss_theme", "compile_shader_pso"],
        "JSON and text snapshot serialization contain exact context and chronological breadcrumbs"
    )
}

// 11. Live game-state context updates appear accurately in subsequent captured snapshots
do {
    var wd = HangWatchdog(startTime: 0.0)
    wd.updateContext { ctx in
        ctx.scene = "open_world_marsh"
        ctx.level = 24
        ctx.qualityTier = .medium
        ctx.memoryMB = 940
        ctx.thermalState = .critical
    }
    wd.recordHeartbeat(now: 1.0)
    let rep = wd.tickWatchdog(now: 3.2)
    check(
        rep?.context == GameContext(scene: "open_world_marsh", level: 24, qualityTier: .medium, memoryMB: 940, thermalState: .critical),
        "live context updates are reflected in captured hang snapshots"
    )
}

// 12. Determinism across two independent watchdog runs + ring-buffer push throughput benchmark
var benchPushMs = 0.0
var benchPushesPerSec = 0.0
do {
    func simulateSession() -> (String, String, Int) {
        var wd = HangWatchdog(
            config: WatchdogConfig(breadcrumbCapacity: 8),
            initialContext: GameContext(scene: "arena_1", level: 5, qualityTier: .high, memoryMB: 512, thermalState: .nominal),
            startTime: 0.0
        )
        for i in 1...12 {
            let t = Double(i) * 0.016
            wd.addBreadcrumb(timestamp: t, category: .gameplay, message: "tick_\(i)", payload: Double(i))
            wd.recordHeartbeat(now: t)
        }
        // 80ms hitch
        wd.recordHeartbeat(now: 0.280)
        // Background 10s
        wd.setLifecycle(.backgrounded, now: 0.300)
        _ = wd.tickWatchdog(now: 10.300)
        wd.setLifecycle(.active, now: 10.300)
        // Fatal stall at +5.2s
        let report = wd.tickWatchdog(now: 15.500)!
        return (report.serializeText(), report.serializeJSON(), wd.hitchCount)
    }

    let (tA, jA, hA) = simulateSession()
    let (tB, jB, hB) = simulateSession()
    check(tA == tB && jA == jB && hA == hB && hA == 1, "watchdog simulation and report serialization are bit-identical across runs")

    // Measure 100,000 ring-buffer pushes
    var ring = BreadcrumbRingBuffer(capacity: 64)
    let t0 = ProcessInfo.processInfo.systemUptime
    for i in 0..<100_000 {
        ring.push(timestamp: Double(i) * 0.001, category: .gameplay, message: "frame_event", payload: Double(i))
    }
    let dt = max(1e-6, ProcessInfo.processInfo.systemUptime - t0)
    benchPushMs = dt * 1000.0
    benchPushesPerSec = 100_000.0 / dt
    if ring.totalWritten == 0 { print("unreachable") }
}

print(String(format: "metrics: ring_push_100k=%.2fms (%.0f pushes/s)", benchPushMs, benchPushesPerSec))
print("checks: \(passedChecks) passed, \(failedChecks) failed")
if failedChecks > 0 {
    exit(1)
}
print("all checks PASS")
