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

func makeDefaultConfig() -> NotificationQueueConfig {
    NotificationQueueConfig(
        maxVisibleToasts: 2,
        maxPendingModals: 16,
        maxPendingToasts: 32,
        globalMinInterval: 0.4,
        tokenBucketCapacity: 3.0,
        tokenBucketRefillPerSec: 1.0,
        categoryCooldowns: [
            "coin_bonus": 2.0,
            "network_warn": 5.0
        ]
    )
}

// 1. Higher-priority modal preempts queued lower-priority modals
do {
    var q = NotificationQueue(config: makeDefaultConfig())
    q.enqueue(NotificationRequest(category: "promo", channel: .modal, priority: .normal, title: "Active Modal"))
    check(q.activeModal?.title == "Active Modal", "first modal activates immediately")

    q.enqueue(NotificationRequest(category: "tip", channel: .modal, priority: .low, title: "Low Tip"))
    q.enqueue(NotificationRequest(category: "reward", channel: .modal, priority: .high, title: "High Reward"))
    q.step(dt: 0.5)
    q.dismissActiveModal()
    check(q.activeModal?.title == "High Reward", "high priority modal jumps ahead of queued low priority modal")
    q.step(dt: 0.5)
    q.dismissActiveModal()
    check(q.activeModal?.title == "Low Tip", "low priority modal displays after high priority dismisses")
}

// 2. Equal priority preserves strict FIFO order
do {
    var q = NotificationQueue(config: makeDefaultConfig())
    q.enqueue(NotificationRequest(category: "m", channel: .modal, priority: .normal, title: "First"))
    q.enqueue(NotificationRequest(category: "m", channel: .modal, priority: .normal, title: "Second"))
    q.enqueue(NotificationRequest(category: "m", channel: .modal, priority: .normal, title: "Third"))
    q.enqueue(NotificationRequest(category: "m", channel: .modal, priority: .normal, title: "Fourth"))

    var order: [String] = []
    while let cur = q.activeModal {
        order.append(cur.title)
        q.step(dt: 1.0)
        q.dismissActiveModal()
    }
    check(order == ["First", "Second", "Third", "Fourth"], "equal priority modals preserve exact FIFO order")
}

// 3. Duplicate key collapses instead of spamming
do {
    var q = NotificationQueue(config: makeDefaultConfig())
    let r1 = q.enqueue(NotificationRequest(dedupeKey: "gold_pickup", category: "loot", channel: .toast, title: "+10 Gold"))
    let r2 = q.enqueue(NotificationRequest(dedupeKey: "gold_pickup", category: "loot", channel: .toast, title: "+20 Gold"))
    let r3 = q.enqueue(NotificationRequest(dedupeKey: "gold_pickup", category: "loot", channel: .toast, title: "+30 Gold"))

    var firstID: UInt64 = 0
    if case .queued(let id) = r1 { firstID = id }
    check(r2 == .merged(id: firstID, collapseCount: 2) && r3 == .merged(id: firstID, collapseCount: 3),
          "duplicate key merges into existing notification with incrementing collapseCount")
    check(q.activeToasts.count == 1 && q.activeToasts[0].item.title == "+30 Gold" && q.stats.deduplicated == 2,
          "active toast updates payload in place without spawning duplicate slots")
}

// 4. Category cooldown blocks rapid repeats until window expires
do {
    var q = NotificationQueue(config: makeDefaultConfig())
    let first = q.enqueue(NotificationRequest(category: "coin_bonus", channel: .toast, title: "Bonus 1"))
    q.step(dt: 0.5)
    let second = q.enqueue(NotificationRequest(category: "coin_bonus", channel: .toast, title: "Bonus 2"))
    var rejectedDuringCooldown = false
    if case .rejectedCooldown(let remaining) = second, abs(remaining - 1.5) < 1e-6 {
        rejectedDuringCooldown = true
    }
    q.step(dt: 1.6) // Total elapsed = 2.1s >= 2.0s cooldown
    let third = q.enqueue(NotificationRequest(category: "coin_bonus", channel: .toast, title: "Bonus 3"))
    var acceptedAfterCooldown = false
    if case .queued = third { acceptedAfterCooldown = true }

    var firstAccepted = false
    if case .queued = first { firstAccepted = true }
    check(firstAccepted && rejectedDuringCooldown && acceptedAfterCooldown && q.stats.rejectedCooldown == 1,
          "category cooldown rejects rapid repeats and re-opens after cooldown elapses")
}

// 5. Global rate limit spaces bursts via minInterval and token bucket
do {
    let cfg = NotificationQueueConfig(
        maxVisibleToasts: 4,
        globalMinInterval: 0.5,
        tokenBucketCapacity: 2.0,
        tokenBucketRefillPerSec: 0.5 // 1 token every 2.0 seconds
    )
    var q = NotificationQueue(config: cfg)
    for i in 1...4 {
        q.enqueue(NotificationRequest(category: "tip_\(i)", channel: .toast, title: "Tip \(i)", displayDuration: 10.0))
    }
    // At t = 0, only 1 dispatches because globalMinInterval blocks the rest on the same frame.
    check(q.activeToasts.count == 1, "global min interval prevents dispatching multiple toasts on the same frame")

    // Step in 0.1s ticks up to 6.0s and record dispatch times.
    for _ in 0..<60 {
        q.step(dt: 0.1)
    }
    let times = q.dispatchHistory.map(\.time)
    var minGap = Double.infinity
    for i in 1..<times.count {
        minGap = min(minGap, times[i] - times[i - 1])
    }
    // First 2 consume the 2 initial tokens (at t=0.0 and t=0.5); 3rd waits for token refill (~2.0s), 4th (~4.0s).
    check(times.count == 4 && minGap >= 0.499 && times[2] >= 1.99 && times[3] >= 3.99,
          "token bucket and min interval space 4-toast burst across expected timeline (times=\(times.map { String(format: "%.2f", $0) }))")
}

// 6. Combat suppression defers non-critical popups and flushes on combat end
do {
    var q = NotificationQueue(config: makeDefaultConfig())
    q.setContext(.activeCombat)
    q.enqueue(NotificationRequest(category: "ach", channel: .modal, priority: .high, title: "Boss Slayer", ttl: 30.0))
    q.enqueue(NotificationRequest(category: "tip", channel: .toast, priority: .normal, title: "Combo Tip", ttl: 30.0))
    q.step(dt: 2.0)

    let suppressedDuringCombat = (q.activeModal == nil && q.activeToasts.isEmpty && q.pendingModals.count == 1 && q.pendingToasts.count == 1)
    q.setContext(.exploration)
    // Modal dispatches immediately on context change; toast dispatches after globalMinInterval.
    let modalFlushed = (q.activeModal?.title == "Boss Slayer")
    q.step(dt: 0.5)
    let toastFlushed = (q.activeToasts.count == 1 && q.activeToasts[0].item.title == "Combo Tip")
    check(suppressedDuringCombat && modalFlushed && toastFlushed,
          "combat context defers non-critical notifications and flushes them when returning to exploration")
}

// 7. Critical popup bypasses combat suppression and rate limit immediately
do {
    var q = NotificationQueue(config: makeDefaultConfig())
    q.setContext(.activeCombat)
    q.enqueue(NotificationRequest(category: "reward", channel: .modal, priority: .high, title: "Deferred Reward"))
    q.enqueue(NotificationRequest(category: "net", channel: .modal, priority: .critical, title: "Connection Lost"))
    check(q.activeModal?.title == "Connection Lost" && q.pendingModals.count == 1,
          "critical modal bypasses combat suppression while deferred modal stays queued")
}

// 8. Stale items expire past TTL and are dropped cleanly
do {
    var q = NotificationQueue(config: makeDefaultConfig())
    q.setContext(.activeCombat)
    q.enqueue(NotificationRequest(category: "flash_sale", channel: .modal, priority: .normal, title: "Stale Alert", ttl: 5.0))
    q.enqueue(NotificationRequest(category: "quest", channel: .modal, priority: .normal, title: "Fresh Quest", ttl: 20.0))
    q.step(dt: 6.0) // 6.0s > 5.0s TTL for Stale Alert, <= 20.0s for Fresh Quest
    q.setContext(.menus)
    check(q.stats.droppedExpired == 1 && q.activeModal?.title == "Fresh Quest" && q.pendingModals.isEmpty,
          "expired pending item past TTL is dropped before flushing remaining fresh modal")
}

// 9. Toast visible slot cap is strictly enforced and refills on expiry
do {
    let cfg = NotificationQueueConfig(
        maxVisibleToasts: 2,
        globalMinInterval: 0.2,
        tokenBucketCapacity: 5.0,
        tokenBucketRefillPerSec: 2.0
    )
    var q = NotificationQueue(config: cfg)
    for i in 1...4 {
        q.enqueue(NotificationRequest(category: "t\(i)", channel: .toast, title: "Toast \(i)", displayDuration: 2.0))
    }
    q.step(dt: 0.5)
    let cappedAtTwo = (q.activeToasts.count == 2 && q.pendingToasts.count == 2)
    q.step(dt: 2.0) // First two expire, slot frees up
    q.step(dt: 0.5)
    let promotedNext = (q.activeToasts.count == 2 && q.activeToasts[0].item.title == "Toast 3" && q.activeToasts[1].item.title == "Toast 4")
    check(cappedAtTwo && promotedNext,
          "visible toast slots never exceed maxVisibleToasts=2 and promote queued toasts after expiry")
}

// 10. Determinism across identical scripted runs
func runScenario() -> (NotificationQueueStats, [String]) {
    var q = NotificationQueue(config: makeDefaultConfig())
    q.setContext(.activeCombat)
    q.enqueue(NotificationRequest(dedupeKey: "xp", category: "xp", channel: .toast, title: "+50 XP", ttl: 10.0))
    q.enqueue(NotificationRequest(dedupeKey: "xp", category: "xp", channel: .toast, title: "+100 XP", ttl: 10.0))
    q.enqueue(NotificationRequest(category: "reward", channel: .modal, priority: .low, title: "Daily Chest", ttl: 4.0))
    q.enqueue(NotificationRequest(category: "level", channel: .modal, priority: .high, title: "Level Up", ttl: 30.0))
    q.step(dt: 5.0)
    q.setContext(.exploration)
    for _ in 0..<20 {
        q.step(dt: 0.25)
        if q.activeModal != nil { q.dismissActiveModal() }
    }
    return (q.stats, q.dispatchHistory.map { String(format: "%.2f:%@:%@", $0.time, $0.channel.rawValue, $0.title) })
}

do {
    let runA = runScenario()
    let runB = runScenario()
    check(runA.0 == runB.0 && runA.1 == runB.1 && !runA.1.isEmpty,
          "identical scripted sequences yield bit-identical stats and dispatch timelines")
}

// Benchmark (for README measured performance note)
do {
    let start = ProcessInfo.processInfo.systemUptime
    var q = NotificationQueue(config: NotificationQueueConfig(
        maxVisibleToasts: 2,
        globalMinInterval: 0.25,
        tokenBucketCapacity: 4.0,
        tokenBucketRefillPerSec: 4.0
    ))
    let iterations = 10_000
    for i in 0..<iterations {
        let ch: NotificationChannel = (i % 5 == 0) ? .modal : .toast
        let prio: NotificationPriority = (i % 13 == 0) ? .high : .normal
        q.enqueue(NotificationRequest(
            dedupeKey: (i % 7 == 0) ? "stack_key" : nil,
            category: "cat_\(i % 8)",
            channel: ch,
            priority: prio,
            title: "Item \(i)",
            ttl: 4.0,
            displayDuration: 1.0
        ))
        q.step(dt: 0.1)
        if i % 4 == 0 { q.dismissActiveModal() }
    }
    let elapsedMs = (ProcessInfo.processInfo.systemUptime - start) * 1000.0
    print(String(format: "benchmark: %d ops in %.2f ms (dispatched modals=%d toasts=%d expired=%d deduped=%d)",
                 iterations, elapsedMs, q.stats.dispatchedModals, q.stats.dispatchedToasts,
                 q.stats.droppedExpired, q.stats.deduplicated))
}

print("checks: \(passed) passed, \(failed) failed")
if failed > 0 {
    exit(1)
}
print("all checks PASS")
