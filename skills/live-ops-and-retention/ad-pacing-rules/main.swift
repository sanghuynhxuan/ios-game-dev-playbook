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

private let minuteSec: Int64 = 60
private let hourSec: Int64 = 3_600
private let daySec: Int64 = 86_400
private let baseUnix: Int64 = 1_767_571_200

// 1. Interstitial is blocked during FTUE grace time and FTUE grace rounds.
do {
    var engine = AdPacingEngine(
        config: AdPacingConfig(ftueGraceSeconds: 300, ftueGraceRounds: 3),
        state: AdPacingState(firstSessionTimestamp: baseUnix)
    )
    engine.recordRoundCompleted(won: true)
    let early = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 100)
    // Even after 5 minutes pass, round count (1 < 3) still blocks.
    let roundsLeft = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 400)
    check(
        !early.allowed && early.primaryBlockReason == .ftueGraceTime(remainingSeconds: 200)
            && !roundsLeft.allowed && roundsLeft.primaryBlockReason == .ftueGraceRounds(remainingRounds: 2),
        "interstitial must be blocked during FTUE grace time and rounds"
    )
}

// 2. Interstitial is allowed after a win once grace period and cooldown pass.
do {
    var engine = AdPacingEngine(state: AdPacingState(firstSessionTimestamp: baseUnix))
    for _ in 0..<3 { engine.recordRoundCompleted(won: true) }
    let decision = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 300)
    check(decision == .allow, "interstitial must be allowed after win once FTUE grace completes")
}

// 3. Interstitial is strictly blocked immediately after a player loss.
do {
    var engine = AdPacingEngine(state: AdPacingState(firstSessionTimestamp: baseUnix))
    for _ in 0..<4 { engine.recordRoundCompleted(won: true) }
    engine.recordRoundCompleted(won: false)
    let afterLoss = engine.evaluate(kind: .interstitial, context: .afterLoss, at: baseUnix + 600)
    let afterWin = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 600)
    check(
        !afterLoss.allowed && afterLoss.primaryBlockReason == .postLossProtection && afterWin.allowed,
        "interstitial must never show immediately after a player loss"
    )
}

// 4. Loss-streak empathy lock blocks menu-break interstitials after 3 consecutive losses and clears on win.
do {
    var engine = AdPacingEngine(
        config: AdPacingConfig(ftueGraceSeconds: 0, ftueGraceRounds: 0, lossStreakEmpathyThreshold: 3),
        state: AdPacingState(firstSessionTimestamp: baseUnix)
    )
    for _ in 0..<3 { engine.recordRoundCompleted(won: false) }
    let blockedMenu = engine.evaluate(kind: .interstitial, context: .menuBreak, at: baseUnix + 600)
    engine.recordRoundCompleted(won: true)
    let clearedMenu = engine.evaluate(kind: .interstitial, context: .menuBreak, at: baseUnix + 650)
    check(
        !blockedMenu.allowed && blockedMenu.primaryBlockReason == .lossStreakEmpathy(consecutiveLosses: 3)
            && clearedMenu.allowed,
        "3 consecutive losses should trigger empathy lock on menu breaks until the next win"
    )
}

// 5. Interstitial is blocked within cooldown window and reopens right at cooldown expiry.
do {
    var engine = AdPacingEngine(
        config: AdPacingConfig(ftueGraceSeconds: 0, ftueGraceRounds: 0, interstitialCooldownSeconds: 120),
        state: AdPacingState(firstSessionTimestamp: baseUnix)
    )
    engine.recordImpression(.interstitial, at: baseUnix + 500)
    let tooSoon = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 575)
    let exactReady = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 620)
    check(
        !tooSoon.allowed && tooSoon.primaryBlockReason == .interstitialCooldown(remainingSeconds: 45)
            && exactReady.allowed,
        "interstitial must respect 120s cooldown and reopen at exact expiry"
    )
}

// 6. Hourly rolling cap stops excess interstitials and reopens after 1h rolling window.
do {
    var engine = AdPacingEngine(
        config: AdPacingConfig(
            ftueGraceSeconds: 0,
            ftueGraceRounds: 0,
            interstitialCooldownSeconds: 60,
            hourlyInterstitialCap: 3,
            dailyInterstitialCap: 20
        ),
        state: AdPacingState(firstSessionTimestamp: baseUnix)
    )
    engine.recordImpression(.interstitial, at: baseUnix + 100)
    engine.recordImpression(.interstitial, at: baseUnix + 500)
    engine.recordImpression(.interstitial, at: baseUnix + 900)
    let capped = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 1_200)
    // Oldest impression was at +100; at +3,700 its age is 3,600s -> rolls out of 1h window.
    let reopened = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 3_700)
    check(
        !capped.allowed && capped.primaryBlockReason == .hourlyCapReached(count: 3, cap: 3)
            && reopened.allowed,
        "hourly rolling cap must block 4th interstitial inside 1h and reopen once oldest ages past 3600s"
    )
}

// 7. Daily rolling cap stops excess interstitials and reopens past 24h.
do {
    var engine = AdPacingEngine(
        config: AdPacingConfig(
            ftueGraceSeconds: 0,
            ftueGraceRounds: 0,
            interstitialCooldownSeconds: 60,
            hourlyInterstitialCap: 10,
            dailyInterstitialCap: 4
        ),
        state: AdPacingState(firstSessionTimestamp: baseUnix)
    )
    for i in 0..<4 {
        engine.recordImpression(.interstitial, at: baseUnix + Int64(i) * 2 * hourSec)
    }
    let capped = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 10 * hourSec)
    let nextDay = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + daySec)
    check(
        !capped.allowed && capped.primaryBlockReason == .dailyCapReached(count: 4, cap: 4)
            && nextDay.allowed,
        "daily rolling cap must block excess interstitials until oldest rolls past 24h"
    )
}

// 8. Rewarded ad is allowed even during interstitial cooldown and FTUE grace.
do {
    var engine = AdPacingEngine(
        config: AdPacingConfig(ftueGraceSeconds: 600, ftueGraceRounds: 5, interstitialCooldownSeconds: 180),
        state: AdPacingState(firstSessionTimestamp: baseUnix)
    )
    engine.recordImpression(.interstitial, at: baseUnix + 10)
    let inter = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 30)
    let rewarded = engine.evaluate(kind: .rewarded, context: .rewardedOptIn, at: baseUnix + 30)
    check(!inter.allowed && rewarded.allowed, "rewarded opt-in must remain available during cooldown and FTUE")
}

// 9. Watching a rewarded ad pushes back the next interstitial timer to avoid double-hitting players.
do {
    var engine = AdPacingEngine(
        config: AdPacingConfig(
            ftueGraceSeconds: 0,
            ftueGraceRounds: 0,
            interstitialCooldownSeconds: 120,
            rewardedPushbackSeconds: 90
        ),
        state: AdPacingState(firstSessionTimestamp: baseUnix)
    )
    engine.recordImpression(.rewarded, at: baseUnix + 1_000)
    let rightAfter = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 1_030)
    let afterPushback = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 1_090)
    check(
        !rightAfter.allowed && rightAfter.primaryBlockReason == .interstitialCooldown(remainingSeconds: 60)
            && afterPushback.allowed && engine.state.rewardedImpressionsCount == 1,
        "watching a rewarded ad must push back next interstitial by rewardedPushbackSeconds"
    )
}

// 10. hasNoAdsEntitlement blocks all interstitials while still permitting voluntary rewarded ads.
do {
    let engine = AdPacingEngine(
        config: AdPacingConfig(ftueGraceSeconds: 0, ftueGraceRounds: 0),
        state: AdPacingState(firstSessionTimestamp: baseUnix, hasNoAdsEntitlement: true)
    )
    let interWin = engine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 500)
    let interMenu = engine.evaluate(kind: .interstitial, context: .menuBreak, at: baseUnix + 500)
    let rewarded = engine.evaluate(kind: .rewarded, context: .rewardedOptIn, at: baseUnix + 500)
    check(
        !interWin.allowed && interWin.primaryBlockReason == .noAdsEntitlement
            && !interMenu.allowed && interMenu.primaryBlockReason == .noAdsEntitlement
            && rewarded.allowed,
        "hasNoAdsEntitlement must block all interstitials while still allowing rewarded opt-in"
    )
}

// 11. Reason codes report all simultaneous blocking conditions cleanly.
do {
    let engine = AdPacingEngine(
        config: AdPacingConfig(ftueGraceSeconds: 300, ftueGraceRounds: 3),
        state: AdPacingState(firstSessionTimestamp: baseUnix, hasNoAdsEntitlement: true)
    )
    let decision = engine.evaluate(kind: .interstitial, context: .afterLoss, at: baseUnix + 60)
    let expectedReasons: [AdBlockReason] = [
        .noAdsEntitlement,
        .postLossProtection,
        .ftueGraceTime(remainingSeconds: 240),
        .ftueGraceRounds(remainingRounds: 3)
    ]
    check(
        !decision.allowed && decision.primaryBlockReason == .noAdsEntitlement
            && decision.allBlockReasons == expectedReasons,
        "allBlockReasons must enumerate every active blocking rule in priority order"
    )
}

// 12. Determinism + 1,000-round seeded session simulation & micro-benchmark.
do {
    struct SimReport: Equatable {
        let interstitialsShown: Int
        let rewardedShown: Int
        let blockedPostLoss: Int
        let blockedCooldown: Int
        let blockedCap: Int
        let blockedFtue: Int
    }

    func simulate(seed: UInt64) -> SimReport {
        var rng = SplitMix64(state: seed)
        var engine = AdPacingEngine(
            config: AdPacingConfig(),
            state: AdPacingState(firstSessionTimestamp: baseUnix)
        )
        var now = baseUnix
        var interShown = 0
        var rewShown = 0
        var postLoss = 0
        var cooldown = 0
        var cap = 0
        var ftue = 0

        for round in 0..<1_000 {
            // Simulate realistic multi-day sessions: 45-90s per round, 4h gap every 25 rounds.
            now += Int64(rng.nextInt(in: 45...90))
            if round > 0 && round % 25 == 0 {
                now += 4 * hourSec
            }
            let won = rng.nextInt(in: 1...100) <= 58
            engine.recordRoundCompleted(won: won)

            // 18% chance player opts into a rewarded ad (revive or 2x bonus).
            if rng.nextInt(in: 1...100) <= 18 {
                if engine.evaluate(kind: .rewarded, context: .rewardedOptIn, at: now).allowed {
                    engine.recordImpression(.rewarded, at: now)
                    rewShown += 1
                }
            }

            let ctx: PlacementContext = won ? .afterWin : .afterLoss
            let dec = engine.evaluate(kind: .interstitial, context: ctx, at: now)
            if dec.allowed {
                engine.recordImpression(.interstitial, at: now)
                interShown += 1
            } else if let reason = dec.primaryBlockReason {
                switch reason {
                case .postLossProtection, .lossStreakEmpathy: postLoss += 1
                case .interstitialCooldown: cooldown += 1
                case .hourlyCapReached, .dailyCapReached: cap += 1
                case .ftueGraceTime, .ftueGraceRounds: ftue += 1
                default: break
                }
            }
        }
        return SimReport(
            interstitialsShown: interShown,
            rewardedShown: rewShown,
            blockedPostLoss: postLoss,
            blockedCooldown: cooldown,
            blockedCap: cap,
            blockedFtue: ftue
        )
    }

    let reportA = simulate(seed: 0xAD5_2026)
    let reportB = simulate(seed: 0xAD5_2026)
    check(reportA == reportB && reportA.interstitialsShown > 0 && reportA.blockedPostLoss > 0, "seeded ad pacing simulation must be 100% deterministic")

    // Micro-benchmark: 200,000 evaluate() calls with active rolling impression history
    var benchEngine = AdPacingEngine(state: AdPacingState(firstSessionTimestamp: baseUnix))
    for _ in 0..<5 { benchEngine.recordRoundCompleted(won: true) }
    for i in 0..<10 { benchEngine.recordImpression(.interstitial, at: baseUnix + 1_000 + Int64(i) * 400) }
    let benchCount = 200_000
    var allowSum = 0
    let tStart = DispatchTime.now().uptimeNanoseconds
    for i in 0..<benchCount {
        let d = benchEngine.evaluate(kind: .interstitial, context: .afterWin, at: baseUnix + 6_000 + Int64(i & 255))
        if d.allowed { allowSum += 1 }
    }
    let elapsedNs = DispatchTime.now().uptimeNanoseconds - tStart
    let nsPerEval = Double(elapsedNs) / Double(benchCount)
    print(String(
        format: "telemetry: 1000-round sim inter=%d rew=%d blkLoss=%d blkCool=%d blkCap=%d blkFtue=%d | bench=%.1f ns/eval (%d evals, sum=%d)",
        reportA.interstitialsShown, reportA.rewardedShown, reportA.blockedPostLoss,
        reportA.blockedCooldown, reportA.blockedCap, reportA.blockedFtue,
        nsPerEval, benchCount, allowSum
    ))
}

print("all checks PASS (\(checkCount))")
