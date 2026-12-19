import Foundation

/// Presentation channel separating blocking modal dialogs from non-blocking HUD toasts.
public enum NotificationChannel: String, Codable, Sendable {
    case modal
    case toast
}

/// Higher numeric value means higher urgency. Equal priority preserves FIFO order.
public enum NotificationPriority: Int, Comparable, Codable, Sendable {
    case low = 0
    case normal = 1
    case high = 2
    case critical = 3

    public static func < (lhs: NotificationPriority, rhs: NotificationPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Controls how a notification behaves during suppressed gameplay states (combat or cutscene).
public enum SuppressionPolicy: String, Codable, Sendable {
    case deferWhileSuppressed
    case dropWhileSuppressed
    case allowAlways
}

/// High-level gameplay state driving popup suppression.
public enum GameplayContext: String, Codable, Sendable {
    case menus
    case exploration
    case activeCombat
    case cutscene

    public var suppressesPopups: Bool {
        self == .activeCombat || self == .cutscene
    }
}

/// Request submitted by game systems to show a popup or toast.
public struct NotificationRequest: Sendable {
    public var dedupeKey: String?
    public var category: String
    public var channel: NotificationChannel
    public var priority: NotificationPriority
    public var title: String
    public var body: String
    public var ttl: Double
    public var displayDuration: Double
    public var suppression: SuppressionPolicy

    public init(
        dedupeKey: String? = nil,
        category: String,
        channel: NotificationChannel,
        priority: NotificationPriority = .normal,
        title: String,
        body: String = "",
        ttl: Double = 15.0,
        displayDuration: Double = 3.0,
        suppression: SuppressionPolicy? = nil
    ) {
        self.dedupeKey = dedupeKey
        self.category = category
        self.channel = channel
        self.priority = priority
        self.title = title
        self.body = body
        self.ttl = ttl
        self.displayDuration = displayDuration
        // Critical notifications bypass suppression by default.
        self.suppression = suppression ?? (priority == .critical ? .allowAlways : .deferWhileSuppressed)
    }
}

/// Concrete queued or active notification with deterministic sequence ID and collapse count.
public struct NotificationItem: Equatable, Sendable {
    public let id: UInt64
    public let dedupeKey: String?
    public let category: String
    public let channel: NotificationChannel
    public let priority: NotificationPriority
    public var title: String
    public var body: String
    public let enqueuedAt: Double
    public let ttl: Double
    public let displayDuration: Double
    public let suppression: SuppressionPolicy
    public var collapseCount: Int

    public func isExpired(at time: Double) -> Bool {
        ttl > 0.0 && (time - enqueuedAt) > ttl
    }
}

/// Active non-blocking toast slot with remaining on-screen duration.
public struct ActiveToast: Equatable, Sendable {
    public var item: NotificationItem
    public var remaining: Double
}

/// Outcome of an `enqueue` call.
public enum EnqueueResult: Equatable, Sendable {
    case queued(id: UInt64)
    case merged(id: UInt64, collapseCount: Int)
    case rejectedCooldown(remaining: Double)
    case rejectedSuppressed
    case droppedOverflow
}

/// Tuning parameters for queue capacities, cooldowns, and global rate limiting.
public struct NotificationQueueConfig: Sendable {
    public var maxVisibleToasts: Int
    public var maxPendingModals: Int
    public var maxPendingToasts: Int
    public var globalMinInterval: Double
    public var tokenBucketCapacity: Double
    public var tokenBucketRefillPerSec: Double
    public var categoryCooldowns: [String: Double]

    public init(
        maxVisibleToasts: Int = 2,
        maxPendingModals: Int = 24,
        maxPendingToasts: Int = 48,
        globalMinInterval: Double = 0.35,
        tokenBucketCapacity: Double = 3.0,
        tokenBucketRefillPerSec: Double = 1.0,
        categoryCooldowns: [String: Double] = [:]
    ) {
        self.maxVisibleToasts = max(1, maxVisibleToasts)
        self.maxPendingModals = max(1, maxPendingModals)
        self.maxPendingToasts = max(1, maxPendingToasts)
        self.globalMinInterval = max(0.0, globalMinInterval)
        self.tokenBucketCapacity = max(1.0, tokenBucketCapacity)
        self.tokenBucketRefillPerSec = max(0.01, tokenBucketRefillPerSec)
        self.categoryCooldowns = categoryCooldowns
    }
}

/// Telemetry counters useful for HUD diagnostics and unit tests.
public struct NotificationQueueStats: Equatable, Sendable {
    public var enqueued: Int = 0
    public var dispatchedModals: Int = 0
    public var dispatchedToasts: Int = 0
    public var deduplicated: Int = 0
    public var rejectedCooldown: Int = 0
    public var rejectedSuppressed: Int = 0
    public var droppedExpired: Int = 0
    public var droppedOverflow: Int = 0
}

/// Deterministic priority notification queue for blocking modals and non-blocking HUD toasts.
public struct NotificationQueue: Sendable {
    public let config: NotificationQueueConfig
    public private(set) var now: Double = 0.0
    public private(set) var context: GameplayContext = .menus
    public private(set) var activeModal: NotificationItem?
    public private(set) var activeToasts: [ActiveToast] = []
    public private(set) var pendingModals: [NotificationItem] = []
    public private(set) var pendingToasts: [NotificationItem] = []
    public private(set) var stats = NotificationQueueStats()
    public private(set) var dispatchHistory: [(time: Double, id: UInt64, channel: NotificationChannel, title: String)] = []

    private var nextID: UInt64 = 1
    private var lastCategoryAccepted: [String: Double] = [:]
    private var lastGlobalDispatch: Double = -.infinity
    private var tokens: Double

    public init(config: NotificationQueueConfig = NotificationQueueConfig()) {
        self.config = config
        self.tokens = config.tokenBucketCapacity
    }

    /// Updates gameplay context. Leaving combat/cutscene flushes deferred notifications on the next dispatch.
    public mutating func setContext(_ newContext: GameplayContext) {
        context = newContext
        dispatchReady()
    }

    /// Enqueues a modal or toast, applying suppression drops, deduplication, and category cooldowns.
    @discardableResult
    public mutating func enqueue(_ request: NotificationRequest) -> EnqueueResult {
        if context.suppressesPopups && request.suppression == .dropWhileSuppressed {
            stats.rejectedSuppressed += 1
            return .rejectedSuppressed
        }

        // Deduplicate against pending items or active toasts before checking category cooldown,
        // so stacking coins or repeated alerts collapse cleanly instead of creating spam.
        if let key = request.dedupeKey {
            if let merged = mergeDuplicate(key: key, request: request) {
                stats.deduplicated += 1
                return .merged(id: merged.id, collapseCount: merged.collapseCount)
            }
        }

        // Enforce per-category cooldown (critical items bypass cooldowns).
        if request.priority < .critical,
           let cooldown = config.categoryCooldowns[request.category],
           cooldown > 0.0,
           let lastTime = lastCategoryAccepted[request.category] {
            let elapsed = now - lastTime
            if elapsed < cooldown {
                stats.rejectedCooldown += 1
                return .rejectedCooldown(remaining: cooldown - elapsed)
            }
        }

        let id = nextID
        nextID += 1

        let item = NotificationItem(
            id: id,
            dedupeKey: request.dedupeKey,
            category: request.category,
            channel: request.channel,
            priority: request.priority,
            title: request.title,
            body: request.body,
            enqueuedAt: now,
            ttl: request.ttl,
            displayDuration: max(0.1, request.displayDuration),
            suppression: request.suppression,
            collapseCount: 1
        )

        lastCategoryAccepted[request.category] = now

        switch request.channel {
        case .modal:
            if pendingModals.count >= config.maxPendingModals {
                if !Self.evictLowestPriority(from: &pendingModals, incoming: item.priority) {
                    stats.droppedOverflow += 1
                    return .droppedOverflow
                }
                stats.droppedOverflow += 1
            }
            Self.insertOrdered(item, into: &pendingModals)
        case .toast:
            if pendingToasts.count >= config.maxPendingToasts {
                if !Self.evictLowestPriority(from: &pendingToasts, incoming: item.priority) {
                    stats.droppedOverflow += 1
                    return .droppedOverflow
                }
                stats.droppedOverflow += 1
            }
            Self.insertOrdered(item, into: &pendingToasts)
        }

        stats.enqueued += 1
        dispatchReady()
        return .queued(id: id)
    }

    /// Dismisses the currently displayed blocking modal and attempts to promote the next eligible modal.
    @discardableResult
    public mutating func dismissActiveModal() -> NotificationItem? {
        let dismissed = activeModal
        activeModal = nil
        dispatchReady()
        return dismissed
    }

    /// Advances simulation clock by `dt` seconds: refills rate-limiter tokens, expires stale items,
    /// ticks down visible toasts, and dispatches eligible notifications.
    public mutating func step(dt: Double) {
        let clampedDt = max(0.0, dt)
        now += clampedDt
        tokens = min(config.tokenBucketCapacity, tokens + clampedDt * config.tokenBucketRefillPerSec)

        // Expire active toasts whose on-screen timer finished.
        var keptToasts: [ActiveToast] = []
        keptToasts.reserveCapacity(activeToasts.count)
        for var slot in activeToasts {
            slot.remaining -= clampedDt
            if slot.remaining > 1e-9 {
                keptToasts.append(slot)
            }
        }
        activeToasts = keptToasts

        stats.droppedExpired += Self.purgeExpired(from: &pendingModals, now: now)
        stats.droppedExpired += Self.purgeExpired(from: &pendingToasts, now: now)
        dispatchReady()
    }

    // MARK: - Internal helpers

    private mutating func mergeDuplicate(key: String, request: NotificationRequest) -> NotificationItem? {
        switch request.channel {
        case .modal:
            if let idx = pendingModals.firstIndex(where: { $0.dedupeKey == key }) {
                pendingModals[idx].collapseCount += 1
                pendingModals[idx].title = request.title
                pendingModals[idx].body = request.body
                return pendingModals[idx]
            }
        case .toast:
            if let idx = activeToasts.firstIndex(where: { $0.item.dedupeKey == key }) {
                activeToasts[idx].item.collapseCount += 1
                activeToasts[idx].item.title = request.title
                activeToasts[idx].item.body = request.body
                activeToasts[idx].remaining = max(activeToasts[idx].remaining, request.displayDuration)
                return activeToasts[idx].item
            }
            if let idx = pendingToasts.firstIndex(where: { $0.dedupeKey == key }) {
                pendingToasts[idx].collapseCount += 1
                pendingToasts[idx].title = request.title
                pendingToasts[idx].body = request.body
                return pendingToasts[idx]
            }
        }
        return nil
    }

    /// Maintains descending priority order, and ascending sequence ID (FIFO) within equal priority.
    private static func insertOrdered(_ item: NotificationItem, into list: inout [NotificationItem]) {
        var insertAt = list.count
        for i in 0..<list.count {
            let existing = list[i]
            if item.priority > existing.priority {
                insertAt = i
                break
            }
        }
        list.insert(item, at: insertAt)
    }

    private static func evictLowestPriority(from list: inout [NotificationItem], incoming: NotificationPriority) -> Bool {
        guard let last = list.last, incoming > last.priority else { return false }
        list.removeLast()
        return true
    }

    private static func purgeExpired(from list: inout [NotificationItem], now: Double) -> Int {
        var kept: [NotificationItem] = []
        kept.reserveCapacity(list.count)
        var expired = 0
        for item in list {
            if item.isExpired(at: now) {
                expired += 1
            } else {
                kept.append(item)
            }
        }
        list = kept
        return expired
    }

    private func isAllowedInCurrentContext(_ item: NotificationItem) -> Bool {
        if !context.suppressesPopups { return true }
        return item.suppression == .allowAlways || item.priority == .critical
    }

    private func canDispatchUnderRateLimit(_ item: NotificationItem) -> Bool {
        if item.priority == .critical { return true }
        let sinceLast = now - lastGlobalDispatch
        return sinceLast + 1e-9 >= config.globalMinInterval && tokens + 1e-9 >= 1.0
    }

    private mutating func consumeRateLimit(for item: NotificationItem) {
        if item.priority < .critical {
            tokens = max(0.0, tokens - 1.0)
        }
        lastGlobalDispatch = now
    }

    private mutating func dispatchReady() {
        // 1. Blocking modal slot (strictly one visible at a time).
        if activeModal == nil {
            if let idx = pendingModals.firstIndex(where: { isAllowedInCurrentContext($0) }) {
                let candidate = pendingModals[idx]
                if canDispatchUnderRateLimit(candidate) {
                    pendingModals.remove(at: idx)
                    consumeRateLimit(for: candidate)
                    activeModal = candidate
                    stats.dispatchedModals += 1
                    dispatchHistory.append((time: now, id: candidate.id, channel: .modal, title: candidate.title))
                }
            }
        }

        // 2. Non-blocking HUD toast slots (up to maxVisibleToasts).
        while activeToasts.count < config.maxVisibleToasts {
            guard let idx = pendingToasts.firstIndex(where: { isAllowedInCurrentContext($0) }) else {
                break
            }
            let candidate = pendingToasts[idx]
            guard canDispatchUnderRateLimit(candidate) else {
                break
            }
            pendingToasts.remove(at: idx)
            consumeRateLimit(for: candidate)
            activeToasts.append(ActiveToast(item: candidate, remaining: candidate.displayDuration))
            stats.dispatchedToasts += 1
            dispatchHistory.append((time: now, id: candidate.id, channel: .toast, title: candidate.title))
        }
    }
}
