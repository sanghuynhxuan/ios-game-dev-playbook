import Foundation

private var checkCount = 0

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checkCount += 1
    if !condition() {
        fputs("FAIL [\(checkCount)]: \(message)\n", stderr)
        exit(1)
    }
}

private let minuteSec: Int64 = 60
private let hourSec: Int64 = 3_600
private let daySec: Int64 = 86_400
// Fixed reference midnight: 2026-01-05 00:00:00 UTC (Monday)
private let day0MidnightUTC: Int64 = 1_767_571_200

private func utcTime(day: Int64, hour: Int64, minute: Int64 = 0) -> Int64 {
    day0MidnightUTC + day * daySec + hour * hourSec + minute * minuteSec
}

// 1. Daytime notification (14:00) schedules at exact requested time.
do {
    let planner = NotificationPlanner()
    let desired = utcTime(day: 0, hour: 14, minute: 0)
    let res = planner.plan(candidates: [
        NotificationCandidate(id: "n1", category: "energy", priority: 5, desiredFireUnix: desired)
    ])
    check(
        res.scheduled.count == 1 && res.scheduled[0].scheduledFireUnix == desired
            && !res.scheduled[0].shiftedFromQuietHours,
        "daytime notification must schedule at exact requested time"
    )
}

// 2. Late evening notification (23:30) shifts forward to 08:00 next morning.
do {
    let planner = NotificationPlanner()
    let desired = utcTime(day: 0, hour: 23, minute: 30)
    let expected = utcTime(day: 1, hour: 8, minute: 0)
    let res = planner.plan(candidates: [
        NotificationCandidate(id: "late", category: "daily", priority: 5, desiredFireUnix: desired)
    ])
    check(
        res.scheduled.count == 1 && res.scheduled[0].scheduledFireUnix == expected
            && res.scheduled[0].shiftedFromQuietHours,
        "23:30 notification must shift to 08:00 next morning"
    )
}

// 3. Early morning notification (02:15) shifts forward to 08:00 same morning.
do {
    let planner = NotificationPlanner()
    let desired = utcTime(day: 0, hour: 2, minute: 15)
    let expected = utcTime(day: 0, hour: 8, minute: 0)
    let res = planner.plan(candidates: [
        NotificationCandidate(id: "early", category: "chest", priority: 5, desiredFireUnix: desired)
    ])
    check(
        res.scheduled.count == 1 && res.scheduled[0].scheduledFireUnix == expected
            && res.scheduled[0].shiftedFromQuietHours,
        "02:15 notification must shift to 08:00 same morning"
    )
}

// 4. Daily cap drops lowest-priority candidate on a crowded day.
do {
    let config = NotificationPlannerConfig(dailyCap: 2, weeklyCap: 10)
    let planner = NotificationPlanner(config: config)
    let res = planner.plan(candidates: [
        NotificationCandidate(id: "low", category: "promo", priority: 1, desiredFireUnix: utcTime(day: 0, hour: 10)),
        NotificationCandidate(id: "mid", category: "energy", priority: 5, desiredFireUnix: utcTime(day: 0, hour: 12)),
        NotificationCandidate(id: "high", category: "guild", priority: 9, desiredFireUnix: utcTime(day: 0, hour: 15))
    ])
    check(
        res.scheduled.map(\.id) == ["mid", "high"]
            && res.dropped == [DroppedNotification(id: "low", category: "promo", reason: .dailyCapExceeded)],
        "daily cap of 2 must keep mid and high and drop lowest-priority candidate"
    )
}

// 5. Weekly cap bounds 7-day rolling window and opens again on day 7.
do {
    let config = NotificationPlannerConfig(dailyCap: 2, weeklyCap: 3, deduplicateByCategory: false)
    let planner = NotificationPlanner(config: config)
    let res = planner.plan(candidates: [
        NotificationCandidate(id: "d0", category: "c", priority: 8, desiredFireUnix: utcTime(day: 0, hour: 12)),
        NotificationCandidate(id: "d2", category: "c", priority: 7, desiredFireUnix: utcTime(day: 2, hour: 12)),
        NotificationCandidate(id: "d4", category: "c", priority: 6, desiredFireUnix: utcTime(day: 4, hour: 12)),
        NotificationCandidate(id: "d5_over", category: "c", priority: 5, desiredFireUnix: utcTime(day: 5, hour: 12)),
        NotificationCandidate(id: "d7_ok", category: "c", priority: 4, desiredFireUnix: utcTime(day: 7, hour: 12))
    ])
    check(
        res.scheduled.map(\.id) == ["d0", "d2", "d4", "d7_ok"]
            && res.dropped == [DroppedNotification(id: "d5_over", category: "c", reason: .weeklyCapExceeded)],
        "weekly cap must block 4th item inside 7-day window and allow day 7 once window rolls"
    )
}

// 6. Same-category duplicate keeps highest-priority (and earliest on priority tie).
do {
    let planner = NotificationPlanner()
    let res = planner.plan(candidates: [
        NotificationCandidate(id: "stamina_old_low", category: "stamina", priority: 3, desiredFireUnix: utcTime(day: 0, hour: 10)),
        NotificationCandidate(id: "stamina_high_late", category: "stamina", priority: 7, desiredFireUnix: utcTime(day: 0, hour: 14)),
        NotificationCandidate(id: "stamina_high_early", category: "stamina", priority: 7, desiredFireUnix: utcTime(day: 0, hour: 11))
    ])
    let droppedIds = Set(res.dropped.map(\.id))
    check(
        res.scheduled.map(\.id) == ["stamina_high_early"]
            && droppedIds == ["stamina_old_low", "stamina_high_late"]
            && res.dropped.allSatisfy { $0.reason == .deduplicatedByCategory(keptId: "stamina_high_early") },
        "same-category dedupe must keep highest-priority earliest entry"
    )
}

// 7. Opted-out category is filtered out and does not consume daily cap.
do {
    let config = NotificationPlannerConfig(dailyCap: 1, weeklyCap: 7, optedOutCategories: ["marketing"])
    let planner = NotificationPlanner(config: config)
    let res = planner.plan(candidates: [
        NotificationCandidate(id: "sale", category: "marketing", priority: 100, desiredFireUnix: utcTime(day: 0, hour: 11)),
        NotificationCandidate(id: "reward", category: "daily", priority: 2, desiredFireUnix: utcTime(day: 0, hour: 13))
    ])
    check(
        res.scheduled.map(\.id) == ["reward"]
            && res.dropped == [DroppedNotification(id: "sale", category: "marketing", reason: .optedOutCategory)],
        "opted-out category must be filtered out without consuming cap slots"
    )
}

// 8. High-priority notification preempts earlier low-priority notification when daily cap is full.
do {
    let config = NotificationPlannerConfig(dailyCap: 1, weeklyCap: 7)
    let planner = NotificationPlanner(config: config)
    let res = planner.plan(candidates: [
        NotificationCandidate(id: "morning_low", category: "tip", priority: 2, desiredFireUnix: utcTime(day: 0, hour: 9)),
        NotificationCandidate(id: "evening_urgent", category: "raid", priority: 10, desiredFireUnix: utcTime(day: 0, hour: 19))
    ])
    check(
        res.scheduled.map(\.id) == ["evening_urgent"]
            && res.dropped == [DroppedNotification(id: "morning_low", category: "tip", reason: .dailyCapExceeded)],
        "high-priority candidate must preempt earlier low-priority candidate when cap is full"
    )
}

// 9. Quiet-hours disabled passes 23:30 unchanged.
do {
    let config = NotificationPlannerConfig(quietHours: QuietHoursConfig(enabled: false))
    let planner = NotificationPlanner(config: config)
    let desired = utcTime(day: 0, hour: 23, minute: 30)
    let res = planner.plan(candidates: [
        NotificationCandidate(id: "night", category: "event", priority: 5, desiredFireUnix: desired)
    ])
    check(
        res.scheduled.count == 1 && res.scheduled[0].scheduledFireUnix == desired
            && !res.scheduled[0].shiftedFromQuietHours,
        "disabled quiet hours must leave 23:30 unchanged"
    )
}

// 10. Negative UTC offset (UTC-8) wraps cleanly across UTC midnight into local 08:00.
do {
    let planner = NotificationPlanner()
    let pstOffset: Int64 = -8 * hourSec
    // 06:30 UTC on day 1 == 22:30 local (UTC-8) on day 0 -> should shift to 08:00 local day 1 == 16:00 UTC day 1
    let desired = utcTime(day: 1, hour: 6, minute: 30)
    let expected = utcTime(day: 1, hour: 16, minute: 0)
    let res = planner.plan(candidates: [
        NotificationCandidate(id: "pst_late", category: "daily", priority: 5, desiredFireUnix: desired, localUtcOffsetSec: pstOffset)
    ])
    check(
        res.scheduled.count == 1 && res.scheduled[0].scheduledFireUnix == expected
            && res.scheduled[0].shiftedFromQuietHours,
        "UTC-8 22:30 local (06:30 UTC) must shift to 08:00 local (16:00 UTC)"
    )
}

// 11. App-return cancellation removes comeback reminders while keeping persistent event alerts.
do {
    let planner = NotificationPlanner()
    let res = planner.plan(candidates: [
        NotificationCandidate(id: "comeback", category: "retention", priority: 4, desiredFireUnix: utcTime(day: 0, hour: 15), cancelOnAppReturn: true),
        NotificationCandidate(id: "tournament", category: "live_event", priority: 9, desiredFireUnix: utcTime(day: 0, hour: 18), cancelOnAppReturn: false)
    ])
    let afterReturn = planner.cancelPendingOnAppReturn(scheduled: res.scheduled)
    check(
        afterReturn.cancelledIds == ["comeback"] && afterReturn.remaining.map(\.id) == ["tournament"],
        "returning to app must cancel cancelOnAppReturn reminders and preserve persistent alerts"
    )
}

// 12. Determinism across input orderings + micro-benchmark.
do {
    let config = NotificationPlannerConfig(dailyCap: 2, weeklyCap: 6, optedOutCategories: ["ads"])
    let planner = NotificationPlanner(config: config)
    var batch: [NotificationCandidate] = []
    let categories = ["daily", "stamina", "guild", "chest", "event", "ads"]
    for i in 0..<24 {
        batch.append(
            NotificationCandidate(
                id: String(format: "n_%02d", i),
                category: categories[i % categories.count],
                priority: (i * 7) % 10,
                desiredFireUnix: utcTime(day: Int64(i / 4), hour: Int64((i * 5) % 24), minute: 30),
                localUtcOffsetSec: -5 * hourSec
            )
        )
    }
    let forward = planner.plan(candidates: batch)
    let reversed = planner.plan(candidates: batch.reversed())
    check(forward == reversed, "plan must be completely deterministic regardless of input candidate order")

    let iterations = 10_000
    let tStart = DispatchTime.now().uptimeNanoseconds
    var totalScheduled = 0
    for _ in 0..<iterations {
        totalScheduled += planner.plan(candidates: batch).scheduled.count
    }
    let elapsedNs = DispatchTime.now().uptimeNanoseconds - tStart
    let usPerPlan = Double(elapsedNs) / Double(iterations) / 1_000.0
    let shiftedCount = forward.scheduled.filter(\.shiftedFromQuietHours).count
    print(String(
        format: "telemetry: 24-candidate batch scheduled=%d dropped=%d shifted=%d | bench=%.2f us/plan (%d runs, checkSum=%d)",
        forward.scheduled.count, forward.dropped.count, shiftedCount, usPerPlan, iterations, totalScheduled
    ))
}

print("all checks PASS (\(checkCount))")
