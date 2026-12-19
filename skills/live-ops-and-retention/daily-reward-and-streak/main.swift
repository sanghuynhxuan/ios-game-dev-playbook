import Foundation

private var checkCount = 0

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checkCount += 1
    if !condition() {
        fputs("FAIL [\(checkCount)]: \(message)\n", stderr)
        exit(1)
    }
}

private struct SplitMix64 {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
    mutating func nextInt(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(next() % span)
    }
}

private let daySec: Int64 = 86_400
private let hourSec: Int64 = 3_600
// Fixed reference epoch: 2026-01-01 09:00:00 UTC
private let baseUnix: Int64 = 1_767_258_000

// 1. First claim grants day 1 reward and initializes streak.
do {
    var engine = DailyRewardEngine(config: .standard7Day())
    let outcome = engine.claim(at: baseUnix, utcOffsetSeconds: 0)
    if case .claimed(let grant) = outcome {
        check(
            grant.reward.dayInCycle == 1 && grant.newStreak == 1 && grant.cycleDay == 1 && grant.cycleNumber == 1
                && !grant.streakWasReset && engine.state.totalClaims == 1,
            "first claim should grant day 1 reward with streak 1"
        )
    } else {
        check(false, "first claim unexpectedly rejected: \(outcome)")
    }
}

// 2. Same-day second claim is rejected.
do {
    var engine = DailyRewardEngine(config: .standard7Day())
    _ = engine.claim(at: baseUnix, utcOffsetSeconds: 0)
    let second = engine.claim(at: baseUnix + 6 * hourSec, utcOffsetSeconds: 0)
    check(
        second == .rejected(.alreadyClaimedToday) && engine.state.totalClaims == 1,
        "same-day second claim must be rejected"
    )
}

// 3. Next-day consecutive claim advances streak to day 2.
do {
    var engine = DailyRewardEngine(config: .standard7Day())
    _ = engine.claim(at: baseUnix, utcOffsetSeconds: 0)
    let nextDay = engine.claim(at: baseUnix + daySec, utcOffsetSeconds: 0)
    if case .claimed(let grant) = nextDay {
        check(
            grant.newStreak == 2 && grant.reward.dayInCycle == 2 && grant.reward.quantity == 150
                && grant.freezesConsumed == 0 && !grant.streakWasReset,
            "next-day claim should advance streak to 2"
        )
    } else {
        check(false, "next-day claim failed: \(nextDay)")
    }
}

// 4. Missing 1 day with a freeze token preserves streak and decrements freeze count.
do {
    var engine = DailyRewardEngine(config: .standard7Day())
    engine.grantFreezeTokens(2)
    _ = engine.claim(at: baseUnix, utcOffsetSeconds: 0)
    _ = engine.claim(at: baseUnix + daySec, utcOffsetSeconds: 0)
    // Skip day 2 (2 days elapsed -> 1 missed calendar day)
    let recovered = engine.claim(at: baseUnix + 3 * daySec, utcOffsetSeconds: 0)
    if case .claimed(let grant) = recovered {
        check(
            grant.newStreak == 3 && grant.freezesConsumed == 1 && !grant.streakWasReset
                && engine.state.streakFreezes == 1,
            "missing 1 day with freeze token should preserve streak and decrement freezes"
        )
    } else {
        check(false, "freeze recovery claim failed: \(recovered)")
    }
}

// 5. Missing 1 day without freeze token resets streak to day 1 while keeping longestStreak.
do {
    var engine = DailyRewardEngine(config: .standard7Day())
    _ = engine.claim(at: baseUnix, utcOffsetSeconds: 0)
    _ = engine.claim(at: baseUnix + daySec, utcOffsetSeconds: 0)
    _ = engine.claim(at: baseUnix + 2 * daySec, utcOffsetSeconds: 0)
    // Skip day 3 -> claim on day 4
    let afterMiss = engine.claim(at: baseUnix + 4 * daySec, utcOffsetSeconds: 0)
    if case .claimed(let grant) = afterMiss {
        check(
            grant.newStreak == 1 && grant.streakWasReset && grant.reward.dayInCycle == 1
                && engine.state.longestStreak == 3 && engine.state.totalClaims == 4,
            "missing 1 day without freeze must reset streak to 1 and preserve longestStreak"
        )
    } else {
        check(false, "post-miss claim failed: \(afterMiss)")
    }
}

// 6. 7-day cycle wraps back to day 1 reward on streak day 8 while currentStreak keeps incrementing.
do {
    var engine = DailyRewardEngine(config: .standard7Day())
    var lastGrant: ClaimGrant?
    for day in 0..<8 {
        if case .claimed(let grant) = engine.claim(at: baseUnix + Int64(day) * daySec, utcOffsetSeconds: 0) {
            lastGrant = grant
        }
    }
    check(
        lastGrant?.newStreak == 8 && lastGrant?.cycleDay == 1 && lastGrant?.cycleNumber == 2
            && lastGrant?.reward.dayInCycle == 1 && engine.state.currentStreak == 8,
        "7-day cycle should wrap reward to day 1 on streak day 8 while total streak keeps incrementing"
    )
}

// 7. 28-day cycle awards day 28 legendary milestone and wraps to day 1 on streak day 29.
do {
    var engine = DailyRewardEngine(config: .standard28Day())
    var day28Grant: ClaimGrant?
    var day29Grant: ClaimGrant?
    for day in 0..<29 {
        if case .claimed(let grant) = engine.claim(at: baseUnix + Int64(day) * daySec, utcOffsetSeconds: 0) {
            if day == 27 { day28Grant = grant }
            if day == 28 { day29Grant = grant }
        }
    }
    check(
        day28Grant?.reward.itemId == "legendary_chest" && day28Grant?.reward.isMilestone == true
            && day29Grant?.newStreak == 29 && day29Grant?.cycleDay == 1 && day29Grant?.cycleNumber == 2,
        "28-day cycle should hit day 28 milestone and wrap cleanly on day 29"
    )
}

// 8. Clock rollback earlier than lastClaimTimestamp is rejected without mutating state.
do {
    var engine = DailyRewardEngine(config: .standard7Day())
    _ = engine.claim(at: baseUnix + 2 * daySec, utcOffsetSeconds: 0)
    let snapshot = engine.state
    let rollback = engine.claim(at: baseUnix + daySec, utcOffsetSeconds: 0)
    check(
        rollback == .rejected(.clockRollback(deltaSeconds: daySec)) && engine.state == snapshot,
        "clock rollback earlier than lastClaimTimestamp must be rejected with zero mutation"
    )
}

// 9. Timezone-hopping forward twice within 18 hours is blocked by minClaimIntervalSeconds.
do {
    var engine = DailyRewardEngine(config: .standard7Day(minClaimIntervalSeconds: 18 * hourSec))
    // Claim at 09:00 UTC in UTC-10 (local 23:00 on previous day)
    _ = engine.claim(at: baseUnix, utcOffsetSeconds: -10 * hourSec)
    // Two hours later, jump device timezone to UTC+14 (jumps forward 2 local calendar days!)
    let hop = engine.claim(at: baseUnix + 2 * hourSec, utcOffsetSeconds: 14 * hourSec)
    check(
        hop == .rejected(.cooldownNotElapsed(remainingSeconds: 16 * hourSec)) && engine.state.totalClaims == 1,
        "rapid eastward timezone hop within 18h must be blocked by minClaimInterval"
    )
}

// 10. Missing 3 days breaks streak even with 1 freeze token and does NOT waste that token.
do {
    var engine = DailyRewardEngine(config: .standard7Day())
    engine.grantFreezeTokens(1)
    _ = engine.claim(at: baseUnix, utcOffsetSeconds: 0)
    _ = engine.claim(at: baseUnix + daySec, utcOffsetSeconds: 0)
    // Gap of 4 days => 3 missed days; 1 freeze token cannot cover it
    let afterBigGap = engine.claim(at: baseUnix + 5 * daySec, utcOffsetSeconds: 0)
    if case .claimed(let grant) = afterBigGap {
        check(
            grant.newStreak == 1 && grant.streakWasReset && grant.freezesConsumed == 0
                && engine.state.streakFreezes == 1,
            "missing 3 days must break streak even with 1 freeze token and preserve the unused token"
        )
    } else {
        check(false, "claim after 3 missed days failed: \(afterBigGap)")
    }
}

// 11. Westward timezone shift (local day index drops while UTC increases) cannot double-claim.
do {
    var engine = DailyRewardEngine(config: .standard7Day())
    // 2026-01-01 01:00 UTC in UTC+0 -> local day N
    let t0: Int64 = 1_767_229_200
    _ = engine.claim(at: t0, utcOffsetSeconds: 0)
    // 2 hours later, player flies west to UTC-8 -> local time is 19:00 on day N-1
    let west = engine.claim(at: t0 + 2 * hourSec, utcOffsetSeconds: -8 * hourSec)
    check(
        west == .rejected(.alreadyClaimedToday) && engine.state.totalClaims == 1,
        "westward timezone shift re-entering yesterday must not allow double-claim"
    )
}

// 12. Determinism + 365-day simulation telemetry & micro-benchmark.
do {
    func simulate(seed: UInt64) -> (DailyRewardState, Int, Int, Int) {
        var rng = SplitMix64(state: seed)
        var engine = DailyRewardEngine(config: .standard28Day(minClaimIntervalSeconds: 18 * hourSec, graceDays: 0, maxFreezeTokens: 3))
        engine.grantFreezeTokens(2)
        var now = baseUnix
        var resets = 0
        var freezesUsed = 0
        var rejections = 0
        for step in 0..<365 {
            if step % 14 == 0 && step > 0 {
                engine.grantFreezeTokens(1)
            }
            let roll = rng.nextInt(in: 1...100)
            if roll <= 78 {
                now += daySec + Int64(rng.nextInt(in: -3...3)) * hourSec
            } else if roll <= 90 {
                now += 2 * daySec // 1 missed day
            } else if roll <= 95 {
                now += 4 * daySec // 3 missed days
            } else {
                now += 4 * hourSec // same-day or too-soon attempt
            }
            switch engine.claim(at: now, utcOffsetSeconds: -5 * hourSec) {
            case .claimed(let g):
                if g.streakWasReset { resets += 1 }
                freezesUsed += g.freezesConsumed
            case .rejected:
                rejections += 1
            }
        }
        return (engine.state, resets, freezesUsed, rejections)
    }

    let runA = simulate(seed: 0xD1A1_4E55)
    let runB = simulate(seed: 0xD1A1_4E55)
    check(runA == runB, "seeded simulation must be 100% deterministic")

    // Micro-benchmark: 200,000 consecutive daily claims
    let benchCount = 200_000
    var benchEngine = DailyRewardEngine(config: .standard28Day())
    let tStart = DispatchTime.now().uptimeNanoseconds
    for i in 0..<benchCount {
        _ = benchEngine.claim(at: baseUnix + Int64(i) * daySec, utcOffsetSeconds: 0)
    }
    let elapsedNs = DispatchTime.now().uptimeNanoseconds - tStart
    let nsPerClaim = Double(elapsedNs) / Double(benchCount)
    print(String(
        format: "telemetry: 365-step sim claims=%d longestStreak=%d resets=%d freezesUsed=%d rejections=%d | bench=%.1f ns/claim (%d claims)",
        runA.0.totalClaims, runA.0.longestStreak, runA.1, runA.2, runA.3, nsPerClaim, benchCount
    ))
}

print("all checks PASS (\(checkCount))")
