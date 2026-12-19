import Foundation

public enum AdKind: Equatable {
    case interstitial
    case rewarded
}

public enum PlacementContext: Equatable {
    case afterWin
    case afterLoss
    case menuBreak
    case rewardedOptIn
}

public enum AdBlockReason: Equatable, CustomStringConvertible {
    case invalidContextForAdKind
    case noAdsEntitlement
    case postLossProtection
    case lossStreakEmpathy(consecutiveLosses: Int)
    case ftueGraceTime(remainingSeconds: Int64)
    case ftueGraceRounds(remainingRounds: Int)
    case interstitialCooldown(remainingSeconds: Int64)
    case hourlyCapReached(count: Int, cap: Int)
    case dailyCapReached(count: Int, cap: Int)

    public var description: String {
        switch self {
        case .invalidContextForAdKind:
            return "invalidContextForAdKind"
        case .noAdsEntitlement:
            return "noAdsEntitlement"
        case .postLossProtection:
            return "postLossProtection"
        case .lossStreakEmpathy(let losses):
            return "lossStreakEmpathy(\(losses))"
        case .ftueGraceTime(let rem):
            return "ftueGraceTime(\(rem)s)"
        case .ftueGraceRounds(let rem):
            return "ftueGraceRounds(\(rem))"
        case .interstitialCooldown(let rem):
            return "interstitialCooldown(\(rem)s)"
        case .hourlyCapReached(let count, let cap):
            return "hourlyCapReached(\(count)/\(cap))"
        case .dailyCapReached(let count, let cap):
            return "dailyCapReached(\(count)/\(cap))"
        }
    }
}

public struct AdDecision: Equatable {
    public let allowed: Bool
    public let primaryBlockReason: AdBlockReason?
    public let allBlockReasons: [AdBlockReason]

    public static let allow = AdDecision(allowed: true, primaryBlockReason: nil, allBlockReasons: [])

    public static func block(_ reasons: [AdBlockReason]) -> AdDecision {
        AdDecision(allowed: false, primaryBlockReason: reasons.first, allBlockReasons: reasons)
    }
}

public struct AdPacingConfig: Equatable {
    public let ftueGraceSeconds: Int64
    public let ftueGraceRounds: Int
    public let interstitialCooldownSeconds: Int64
    public let rewardedPushbackSeconds: Int64
    public let hourlyInterstitialCap: Int
    public let dailyInterstitialCap: Int
    public let blockImmediatelyAfterLoss: Bool
    public let lossStreakEmpathyThreshold: Int

    public init(
        ftueGraceSeconds: Int64 = 300,
        ftueGraceRounds: Int = 3,
        interstitialCooldownSeconds: Int64 = 120,
        rewardedPushbackSeconds: Int64 = 120,
        hourlyInterstitialCap: Int = 4,
        dailyInterstitialCap: Int = 15,
        blockImmediatelyAfterLoss: Bool = true,
        lossStreakEmpathyThreshold: Int = 3
    ) {
        self.ftueGraceSeconds = max(0, ftueGraceSeconds)
        self.ftueGraceRounds = max(0, ftueGraceRounds)
        self.interstitialCooldownSeconds = max(0, interstitialCooldownSeconds)
        self.rewardedPushbackSeconds = max(0, rewardedPushbackSeconds)
        self.hourlyInterstitialCap = max(0, hourlyInterstitialCap)
        self.dailyInterstitialCap = max(0, dailyInterstitialCap)
        self.blockImmediatelyAfterLoss = blockImmediatelyAfterLoss
        self.lossStreakEmpathyThreshold = max(0, lossStreakEmpathyThreshold)
    }
}

public struct AdPacingState: Equatable {
    public let firstSessionTimestamp: Int64
    public var completedRounds: Int
    public var consecutiveLosses: Int
    public var hasNoAdsEntitlement: Bool
    public var nextInterstitialAllowedAt: Int64
    public var interstitialImpressions: [Int64]
    public var rewardedImpressionsCount: Int

    public init(
        firstSessionTimestamp: Int64,
        completedRounds: Int = 0,
        consecutiveLosses: Int = 0,
        hasNoAdsEntitlement: Bool = false,
        nextInterstitialAllowedAt: Int64 = 0,
        interstitialImpressions: [Int64] = [],
        rewardedImpressionsCount: Int = 0
    ) {
        self.firstSessionTimestamp = firstSessionTimestamp
        self.completedRounds = completedRounds
        self.consecutiveLosses = consecutiveLosses
        self.hasNoAdsEntitlement = hasNoAdsEntitlement
        self.nextInterstitialAllowedAt = nextInterstitialAllowedAt
        self.interstitialImpressions = interstitialImpressions
        self.rewardedImpressionsCount = rewardedImpressionsCount
    }
}

public struct AdPacingEngine {
    public let config: AdPacingConfig
    public private(set) var state: AdPacingState

    public init(config: AdPacingConfig = AdPacingConfig(), state: AdPacingState) {
        self.config = config
        self.state = state
    }

    public mutating func setNoAdsEntitlement(_ enabled: Bool) {
        state.hasNoAdsEntitlement = enabled
    }

    public mutating func recordRoundCompleted(won: Bool) {
        state.completedRounds += 1
        if won {
            state.consecutiveLosses = 0
        } else {
            state.consecutiveLosses += 1
        }
    }

    /// Evaluates whether an ad of `kind` may be shown in `context` at `nowUnix`.
    public func evaluate(
        kind: AdKind,
        context: PlacementContext,
        at nowUnix: Int64
    ) -> AdDecision {
        switch kind {
        case .rewarded:
            guard context == .rewardedOptIn else {
                return .block([.invalidContextForAdKind])
            }
            // Voluntary rewarded ads bypass No-Ads, FTUE grace, cooldown, and interstitial caps.
            return .allow

        case .interstitial:
            guard context != .rewardedOptIn else {
                return .block([.invalidContextForAdKind])
            }

            var reasons: [AdBlockReason] = []

            // 1. Hard paid entitlement override.
            if state.hasNoAdsEntitlement {
                reasons.append(.noAdsEntitlement)
            }

            // 2. Player-respect rule: never show an interstitial immediately after a loss.
            if config.blockImmediatelyAfterLoss && context == .afterLoss {
                reasons.append(.postLossProtection)
            }

            // 3. Optional loss-streak empathy lock on menu breaks until player gets a win.
            if config.lossStreakEmpathyThreshold > 0
                && state.consecutiveLosses >= config.lossStreakEmpathyThreshold
                && context != .afterWin
            {
                reasons.append(.lossStreakEmpathy(consecutiveLosses: state.consecutiveLosses))
            }

            // 4. FTUE grace window (both time and minimum rounds must clear).
            let elapsedSinceInstall = nowUnix - state.firstSessionTimestamp
            if elapsedSinceInstall < config.ftueGraceSeconds {
                reasons.append(.ftueGraceTime(remainingSeconds: config.ftueGraceSeconds - elapsedSinceInstall))
            }
            if state.completedRounds < config.ftueGraceRounds {
                reasons.append(.ftueGraceRounds(remainingRounds: config.ftueGraceRounds - state.completedRounds))
            }

            // 5. Interstitial cooldown (also pushed back after a voluntary rewarded ad).
            if nowUnix < state.nextInterstitialAllowedAt {
                reasons.append(.interstitialCooldown(remainingSeconds: state.nextInterstitialAllowedAt - nowUnix))
            }

            // 6. Rolling hourly and daily frequency caps.
            let hourCount = rollingCount(windowSeconds: 3_600, at: nowUnix)
            if hourCount >= config.hourlyInterstitialCap {
                reasons.append(.hourlyCapReached(count: hourCount, cap: config.hourlyInterstitialCap))
            }

            let dayCount = rollingCount(windowSeconds: 86_400, at: nowUnix)
            if dayCount >= config.dailyInterstitialCap {
                reasons.append(.dailyCapReached(count: dayCount, cap: config.dailyInterstitialCap))
            }

            return reasons.isEmpty ? .allow : .block(reasons)
        }
    }

    /// Records an impression and updates cooldown timers and rolling impression windows.
    public mutating func recordImpression(_ kind: AdKind, at nowUnix: Int64) {
        switch kind {
        case .interstitial:
            let cutoff = nowUnix - 86_400
            state.interstitialImpressions.removeAll { $0 <= cutoff }
            state.interstitialImpressions.append(nowUnix)
            state.nextInterstitialAllowedAt = max(
                state.nextInterstitialAllowedAt,
                nowUnix + config.interstitialCooldownSeconds
            )
        case .rewarded:
            state.rewardedImpressionsCount += 1
            if config.rewardedPushbackSeconds > 0 {
                state.nextInterstitialAllowedAt = max(
                    state.nextInterstitialAllowedAt,
                    nowUnix + config.rewardedPushbackSeconds
                )
            }
        }
    }

    private func rollingCount(windowSeconds: Int64, at nowUnix: Int64) -> Int {
        var count = 0
        for ts in state.interstitialImpressions {
            let age = nowUnix - ts
            if age >= 0 && age < windowSeconds {
                count += 1
            }
        }
        return count
    }
}
