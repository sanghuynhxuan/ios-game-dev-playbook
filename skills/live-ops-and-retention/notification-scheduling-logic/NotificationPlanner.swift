import Foundation

public struct NotificationCandidate: Equatable {
    public let id: String
    public let category: String
    public let priority: Int
    public let desiredFireUnix: Int64
    public let localUtcOffsetSec: Int64
    public let cancelOnAppReturn: Bool

    public init(
        id: String,
        category: String,
        priority: Int,
        desiredFireUnix: Int64,
        localUtcOffsetSec: Int64 = 0,
        cancelOnAppReturn: Bool = true
    ) {
        self.id = id
        self.category = category
        self.priority = priority
        self.desiredFireUnix = desiredFireUnix
        self.localUtcOffsetSec = localUtcOffsetSec
        self.cancelOnAppReturn = cancelOnAppReturn
    }
}

public struct QuietHoursConfig: Equatable {
    public let enabled: Bool
    public let startMinuteOfDay: Int
    public let endMinuteOfDay: Int

    public init(enabled: Bool = true, startMinuteOfDay: Int = 22 * 60, endMinuteOfDay: Int = 8 * 60) {
        self.enabled = enabled
        self.startMinuteOfDay = max(0, min(1439, startMinuteOfDay))
        self.endMinuteOfDay = max(0, min(1439, endMinuteOfDay))
    }
}

public struct NotificationPlannerConfig: Equatable {
    public let quietHours: QuietHoursConfig
    public let dailyCap: Int
    public let weeklyCap: Int
    public let optedOutCategories: Set<String>
    public let deduplicateByCategory: Bool

    public init(
        quietHours: QuietHoursConfig = QuietHoursConfig(),
        dailyCap: Int = 2,
        weeklyCap: Int = 7,
        optedOutCategories: Set<String> = [],
        deduplicateByCategory: Bool = true
    ) {
        self.quietHours = quietHours
        self.dailyCap = max(0, dailyCap)
        self.weeklyCap = max(0, weeklyCap)
        self.optedOutCategories = optedOutCategories
        self.deduplicateByCategory = deduplicateByCategory
    }
}

public struct ScheduledNotification: Equatable {
    public let id: String
    public let category: String
    public let priority: Int
    public let desiredFireUnix: Int64
    public let scheduledFireUnix: Int64
    public let localUtcOffsetSec: Int64
    public let shiftedFromQuietHours: Bool
    public let cancelOnAppReturn: Bool
}

public enum NotificationDropReason: Equatable, CustomStringConvertible {
    case alreadyInPast
    case optedOutCategory
    case deduplicatedByCategory(keptId: String)
    case dailyCapExceeded
    case weeklyCapExceeded

    public var description: String {
        switch self {
        case .alreadyInPast: return "alreadyInPast"
        case .optedOutCategory: return "optedOutCategory"
        case .deduplicatedByCategory(let id): return "deduplicatedByCategory(\(id))"
        case .dailyCapExceeded: return "dailyCapExceeded"
        case .weeklyCapExceeded: return "weeklyCapExceeded"
        }
    }
}

public struct DroppedNotification: Equatable {
    public let id: String
    public let category: String
    public let reason: NotificationDropReason
}

public struct NotificationPlanResult: Equatable {
    public let scheduled: [ScheduledNotification]
    public let dropped: [DroppedNotification]
}

public struct NotificationPlanner {
    public let config: NotificationPlannerConfig

    public init(config: NotificationPlannerConfig = NotificationPlannerConfig()) {
        self.config = config
    }

    public static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        let r = a % b
        return (r != 0 && ((r < 0) != (b < 0))) ? (q - 1) : q
    }

    public static func localDayIndex(unixSeconds: Int64, utcOffsetSeconds: Int64) -> Int64 {
        floorDiv(unixSeconds + utcOffsetSeconds, 86_400)
    }

    /// Shifts a fire timestamp forward to the next quiet-hours exit if it lands inside quiet hours.
    public func adjustForQuietHours(
        desiredFireUnix: Int64,
        localUtcOffsetSec: Int64
    ) -> (fireUnix: Int64, shifted: Bool) {
        let qh = config.quietHours
        guard qh.enabled, qh.startMinuteOfDay != qh.endMinuteOfDay else {
            return (desiredFireUnix, false)
        }

        let localSec = desiredFireUnix + localUtcOffsetSec
        let localDay = Self.floorDiv(localSec, 86_400)
        let secOfDay = localSec - localDay * 86_400
        let startSec = Int64(qh.startMinuteOfDay) * 60
        let endSec = Int64(qh.endMinuteOfDay) * 60

        if startSec > endSec {
            // Midnight-wrapping window, e.g. 22:00 to 08:00.
            if secOfDay >= startSec {
                let targetLocal = (localDay + 1) * 86_400 + endSec
                return (targetLocal - localUtcOffsetSec, true)
            } else if secOfDay < endSec {
                let targetLocal = localDay * 86_400 + endSec
                return (targetLocal - localUtcOffsetSec, true)
            }
            return (desiredFireUnix, false)
        } else {
            // Same-day window, e.g. 01:00 to 06:00.
            if secOfDay >= startSec && secOfDay < endSec {
                let targetLocal = localDay * 86_400 + endSec
                return (targetLocal - localUtcOffsetSec, true)
            }
            return (desiredFireUnix, false)
        }
    }

    /// Builds a deterministic notification schedule enforcing opt-outs, quiet hours, category dedupe, and daily/weekly caps.
    public func plan(
        candidates: [NotificationCandidate],
        nowUnix: Int64? = nil,
        recentDeliveredUnix: [Int64] = []
    ) -> NotificationPlanResult {
        var dropped: [DroppedNotification] = []
        var shiftedPool: [ScheduledNotification] = []

        // 1. Filter past and opted-out candidates, then shift quiet hours.
        for c in candidates {
            if let now = nowUnix, c.desiredFireUnix < now {
                dropped.append(DroppedNotification(id: c.id, category: c.category, reason: .alreadyInPast))
                continue
            }
            if config.optedOutCategories.contains(c.category) {
                dropped.append(DroppedNotification(id: c.id, category: c.category, reason: .optedOutCategory))
                continue
            }
            let adjusted = adjustForQuietHours(
                desiredFireUnix: c.desiredFireUnix,
                localUtcOffsetSec: c.localUtcOffsetSec
            )
            shiftedPool.append(
                ScheduledNotification(
                    id: c.id,
                    category: c.category,
                    priority: c.priority,
                    desiredFireUnix: c.desiredFireUnix,
                    scheduledFireUnix: adjusted.fireUnix,
                    localUtcOffsetSec: c.localUtcOffsetSec,
                    shiftedFromQuietHours: adjusted.shifted,
                    cancelOnAppReturn: c.cancelOnAppReturn
                )
            )
        }

        // 2. Deduplicate by category: keep highest priority, then earliest scheduled time, then smallest id.
        let priorityOrder: (ScheduledNotification, ScheduledNotification) -> Bool = { a, b in
            if a.priority != b.priority { return a.priority > b.priority }
            if a.scheduledFireUnix != b.scheduledFireUnix { return a.scheduledFireUnix < b.scheduledFireUnix }
            return a.id < b.id
        }

        var afterDedupe: [ScheduledNotification] = []
        if config.deduplicateByCategory {
            let grouped = Dictionary(grouping: shiftedPool, by: { $0.category })
            for category in grouped.keys.sorted() {
                let sortedGroup = grouped[category]!.sorted(by: priorityOrder)
                let winner = sortedGroup[0]
                afterDedupe.append(winner)
                for loser in sortedGroup.dropFirst() {
                    dropped.append(
                        DroppedNotification(
                            id: loser.id,
                            category: loser.category,
                            reason: .deduplicatedByCategory(keptId: winner.id)
                        )
                    )
                }
            }
        } else {
            afterDedupe = shiftedPool
        }

        // 3. Enforce daily cap (per local calendar day) and 7-day rolling weekly cap in priority order.
        let prioritized = afterDedupe.sorted(by: priorityOrder)
        var accepted: [ScheduledNotification] = []
        var allFireTimes: [Int64] = recentDeliveredUnix
        let weekSec: Int64 = 7 * 86_400

        for item in prioritized {
            let itemDay = Self.localDayIndex(
                unixSeconds: item.scheduledFireUnix,
                utcOffsetSeconds: item.localUtcOffsetSec
            )
            var countOnDay = 0
            for prev in recentDeliveredUnix {
                if Self.localDayIndex(unixSeconds: prev, utcOffsetSeconds: item.localUtcOffsetSec) == itemDay {
                    countOnDay += 1
                }
            }
            for acc in accepted {
                if Self.localDayIndex(unixSeconds: acc.scheduledFireUnix, utcOffsetSeconds: item.localUtcOffsetSec) == itemDay {
                    countOnDay += 1
                }
            }
            if countOnDay >= config.dailyCap {
                dropped.append(DroppedNotification(id: item.id, category: item.category, reason: .dailyCapExceeded))
                continue
            }

            // Rolling 7-day window check across all delivered + accepted + candidate timestamps.
            var testTimes = allFireTimes
            testTimes.append(item.scheduledFireUnix)
            testTimes.sort()
            if exceedsRollingCap(sortedTimes: testTimes, windowSeconds: weekSec, cap: config.weeklyCap) {
                dropped.append(DroppedNotification(id: item.id, category: item.category, reason: .weeklyCapExceeded))
                continue
            }

            accepted.append(item)
            allFireTimes.append(item.scheduledFireUnix)
        }

        accepted.sort { a, b in
            if a.scheduledFireUnix != b.scheduledFireUnix { return a.scheduledFireUnix < b.scheduledFireUnix }
            if a.priority != b.priority { return a.priority > b.priority }
            return a.id < b.id
        }
        dropped.sort { a, b in
            if a.id != b.id { return a.id < b.id }
            return a.category < b.category
        }

        return NotificationPlanResult(scheduled: accepted, dropped: dropped)
    }

    /// Cancels reminders marked `cancelOnAppReturn` when the player opens the app.
    public func cancelPendingOnAppReturn(
        scheduled: [ScheduledNotification]
    ) -> (remaining: [ScheduledNotification], cancelledIds: [String]) {
        var remaining: [ScheduledNotification] = []
        var cancelled: [String] = []
        for item in scheduled {
            if item.cancelOnAppReturn {
                cancelled.append(item.id)
            } else {
                remaining.append(item)
            }
        }
        return (remaining, cancelled)
    }

    private func exceedsRollingCap(sortedTimes: [Int64], windowSeconds: Int64, cap: Int) -> Bool {
        if cap == 0 { return !sortedTimes.isEmpty }
        var left = 0
        for right in 0..<sortedTimes.count {
            while sortedTimes[right] - sortedTimes[left] >= windowSeconds {
                left += 1
            }
            if (right - left + 1) > cap {
                return true
            }
        }
        return false
    }
}
