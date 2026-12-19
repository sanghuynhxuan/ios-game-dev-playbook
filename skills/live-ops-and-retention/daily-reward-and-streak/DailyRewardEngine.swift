import Foundation

public struct DailyReward: Equatable {
    public let dayInCycle: Int
    public let itemId: String
    public let quantity: Int
    public let isMilestone: Bool

    public init(dayInCycle: Int, itemId: String, quantity: Int, isMilestone: Bool = false) {
        self.dayInCycle = dayInCycle
        self.itemId = itemId
        self.quantity = quantity
        self.isMilestone = isMilestone
    }
}

public struct DailyRewardConfig: Equatable {
    public let rewards: [DailyReward]
    public let minClaimIntervalSeconds: Int64
    public let graceDays: Int
    public let maxFreezeTokens: Int

    public init(
        rewards: [DailyReward],
        minClaimIntervalSeconds: Int64 = 18 * 3_600,
        graceDays: Int = 0,
        maxFreezeTokens: Int = 3
    ) {
        self.rewards = rewards
        self.minClaimIntervalSeconds = max(0, minClaimIntervalSeconds)
        self.graceDays = max(0, graceDays)
        self.maxFreezeTokens = max(0, maxFreezeTokens)
    }

    public static func standard7Day(
        minClaimIntervalSeconds: Int64 = 18 * 3_600,
        graceDays: Int = 0,
        maxFreezeTokens: Int = 3
    ) -> DailyRewardConfig {
        DailyRewardConfig(
            rewards: [
                DailyReward(dayInCycle: 1, itemId: "coins", quantity: 100),
                DailyReward(dayInCycle: 2, itemId: "coins", quantity: 150),
                DailyReward(dayInCycle: 3, itemId: "gems", quantity: 10),
                DailyReward(dayInCycle: 4, itemId: "coins", quantity: 250),
                DailyReward(dayInCycle: 5, itemId: "energy", quantity: 5),
                DailyReward(dayInCycle: 6, itemId: "coins", quantity: 400),
                DailyReward(dayInCycle: 7, itemId: "epic_chest", quantity: 1, isMilestone: true)
            ],
            minClaimIntervalSeconds: minClaimIntervalSeconds,
            graceDays: graceDays,
            maxFreezeTokens: maxFreezeTokens
        )
    }

    public static func standard28Day(
        minClaimIntervalSeconds: Int64 = 18 * 3_600,
        graceDays: Int = 0,
        maxFreezeTokens: Int = 3
    ) -> DailyRewardConfig {
        let rewards = (1...28).map { day -> DailyReward in
            if day == 28 {
                return DailyReward(dayInCycle: day, itemId: "legendary_chest", quantity: 1, isMilestone: true)
            } else if day % 7 == 0 {
                return DailyReward(dayInCycle: day, itemId: "gems", quantity: 25 * (day / 7), isMilestone: true)
            } else {
                return DailyReward(dayInCycle: day, itemId: "coins", quantity: 100 + day * 20)
            }
        }
        return DailyRewardConfig(
            rewards: rewards,
            minClaimIntervalSeconds: minClaimIntervalSeconds,
            graceDays: graceDays,
            maxFreezeTokens: maxFreezeTokens
        )
    }
}

public struct DailyRewardState: Equatable {
    public var currentStreak: Int
    public var longestStreak: Int
    public var totalClaims: Int
    public var streakFreezes: Int
    public var lastClaimTimestamp: Int64?
    public var lastClaimDayIndex: Int64?

    public init(
        currentStreak: Int = 0,
        longestStreak: Int = 0,
        totalClaims: Int = 0,
        streakFreezes: Int = 0,
        lastClaimTimestamp: Int64? = nil,
        lastClaimDayIndex: Int64? = nil
    ) {
        self.currentStreak = currentStreak
        self.longestStreak = longestStreak
        self.totalClaims = totalClaims
        self.streakFreezes = streakFreezes
        self.lastClaimTimestamp = lastClaimTimestamp
        self.lastClaimDayIndex = lastClaimDayIndex
    }
}

public enum ClaimRejectionReason: Equatable, CustomStringConvertible {
    case emptyRewardTable
    case clockRollback(deltaSeconds: Int64)
    case alreadyClaimedToday
    case cooldownNotElapsed(remainingSeconds: Int64)

    public var description: String {
        switch self {
        case .emptyRewardTable:
            return "emptyRewardTable"
        case .clockRollback(let delta):
            return "clockRollback(\(delta)s)"
        case .alreadyClaimedToday:
            return "alreadyClaimedToday"
        case .cooldownNotElapsed(let remaining):
            return "cooldownNotElapsed(\(remaining)s)"
        }
    }
}

public struct ClaimGrant: Equatable {
    public let reward: DailyReward
    public let newStreak: Int
    public let cycleDay: Int
    public let cycleNumber: Int
    public let freezesConsumed: Int
    public let graceDaysUsed: Int
    public let streakWasReset: Bool
}

public enum ClaimOutcome: Equatable {
    case claimed(ClaimGrant)
    case rejected(ClaimRejectionReason)
}

public struct DailyRewardEngine {
    public let config: DailyRewardConfig
    public private(set) var state: DailyRewardState

    public init(config: DailyRewardConfig, state: DailyRewardState = DailyRewardState()) {
        self.config = config
        self.state = state
    }

    /// Euclidean floor division so negative shifted timestamps still partition cleanly into 86,400 s days.
    public static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        let r = a % b
        return (r != 0 && ((r < 0) != (b < 0))) ? (q - 1) : q
    }

    /// Returns the integer local calendar day index for a Unix timestamp and fixed UTC offset.
    public static func dayIndex(unixSeconds: Int64, utcOffsetSeconds: Int64) -> Int64 {
        floorDiv(unixSeconds + utcOffsetSeconds, 86_400)
    }

    public mutating func grantFreezeTokens(_ count: Int) {
        guard count > 0 else { return }
        state.streakFreezes = min(config.maxFreezeTokens, state.streakFreezes + count)
    }

    /// Evaluates whether a claim at `nowUnix` would succeed without mutating state.
    public func previewClaim(at nowUnix: Int64, utcOffsetSeconds: Int64 = 0) -> ClaimOutcome {
        var copy = self
        return copy.claim(at: nowUnix, utcOffsetSeconds: utcOffsetSeconds)
    }

    /// Attempts to claim the daily reward at `nowUnix` using `utcOffsetSeconds` for the local day boundary.
    public mutating func claim(at nowUnix: Int64, utcOffsetSeconds: Int64 = 0) -> ClaimOutcome {
        guard !config.rewards.isEmpty else {
            return .rejected(.emptyRewardTable)
        }

        let currentDay = Self.dayIndex(unixSeconds: nowUnix, utcOffsetSeconds: utcOffsetSeconds)

        var newStreak = 1
        var freezesConsumed = 0
        var graceDaysUsed = 0
        var streakWasReset = false

        if let lastTs = state.lastClaimTimestamp, let lastDay = state.lastClaimDayIndex {
            // 1. Monotonic clock guard: reject device clock rollbacks.
            if nowUnix < lastTs {
                return .rejected(.clockRollback(deltaSeconds: lastTs - nowUnix))
            }

            // 2. Calendar day guard: reject same local day (and westward timezone backtrack to a prior day).
            let dayGap = currentDay - lastDay
            if dayGap <= 0 {
                return .rejected(.alreadyClaimedToday)
            }

            // 3. Minimum elapsed interval guard: blocks rapid eastward timezone-hopping exploits.
            let elapsed = nowUnix - lastTs
            if elapsed < config.minClaimIntervalSeconds {
                return .rejected(.cooldownNotElapsed(remainingSeconds: config.minClaimIntervalSeconds - elapsed))
            }

            // 4. Streak progression, grace days, and streak-freeze resolution.
            let missedDays = Int(dayGap - 1)
            if missedDays == 0 {
                newStreak = state.currentStreak + 1
            } else if missedDays <= config.graceDays {
                graceDaysUsed = missedDays
                newStreak = state.currentStreak + 1
            } else {
                let freezesNeeded = missedDays - config.graceDays
                if freezesNeeded <= state.streakFreezes {
                    graceDaysUsed = config.graceDays
                    freezesConsumed = freezesNeeded
                    newStreak = state.currentStreak + 1
                } else {
                    // Gap exceeds available grace + freeze tokens: reset streak without wasting tokens.
                    streakWasReset = true
                    newStreak = 1
                }
            }
        }

        let cycleLength = config.rewards.count
        let cycleIndex = (newStreak - 1) % cycleLength
        let cycleDay = cycleIndex + 1
        let cycleNumber = ((newStreak - 1) / cycleLength) + 1
        let reward = config.rewards[cycleIndex]

        state.streakFreezes -= freezesConsumed
        state.currentStreak = newStreak
        state.longestStreak = max(state.longestStreak, newStreak)
        state.totalClaims += 1
        state.lastClaimTimestamp = nowUnix
        state.lastClaimDayIndex = currentDay

        return .claimed(
            ClaimGrant(
                reward: reward,
                newStreak: newStreak,
                cycleDay: cycleDay,
                cycleNumber: cycleNumber,
                freezesConsumed: freezesConsumed,
                graceDaysUsed: graceDaysUsed,
                streakWasReset: streakWasReset
            )
        )
    }
}
