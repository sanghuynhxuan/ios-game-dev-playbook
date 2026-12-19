import Foundation

// MARK: - Breadcrumb Ring Buffer (Fixed-Capacity, Zero-Allocation Push)

public enum BreadcrumbCategory: String, Equatable {
    case scene
    case gameplay
    case network
    case memory
    case audio
    case input
    case lifecycle
}

public struct Breadcrumb: Equatable {
    public let timestamp: Double
    public let category: BreadcrumbCategory
    public let message: String
    public let payload: Double

    public static let empty = Breadcrumb(timestamp: 0.0, category: .lifecycle, message: "", payload: 0.0)

    public init(timestamp: Double, category: BreadcrumbCategory, message: String, payload: Double = 0.0) {
        self.timestamp = timestamp
        self.category = category
        self.message = message
        self.payload = payload
    }
}

/// Fixed-capacity circular buffer pre-allocated at init time.
/// `push` overwrites the oldest slot in O(1) without resizing or shifting backing storage.
public struct BreadcrumbRingBuffer: Equatable {
    public let capacity: Int
    private var storage: [Breadcrumb]
    private var writeIndex: Int = 0
    public private(set) var count: Int = 0
    public private(set) var totalWritten: UInt64 = 0

    public init(capacity: Int) {
        let cap = max(1, capacity)
        self.capacity = cap
        self.storage = Array(repeating: .empty, count: cap)
    }

    public mutating func push(
        timestamp: Double,
        category: BreadcrumbCategory,
        message: String,
        payload: Double = 0.0
    ) {
        storage[writeIndex] = Breadcrumb(
            timestamp: timestamp,
            category: category,
            message: message,
            payload: payload
        )
        writeIndex = (writeIndex + 1) % capacity
        if count < capacity {
            count += 1
        }
        totalWritten += 1
    }

    /// Returns stored breadcrumbs in exact chronological order (oldest -> newest).
    public func orderedEntries() -> [Breadcrumb] {
        guard count > 0 else { return [] }
        var result: [Breadcrumb] = []
        result.reserveCapacity(count)
        let start = (count == capacity) ? writeIndex : 0
        for i in 0..<count {
            result.append(storage[(start + i) % capacity])
        }
        return result
    }

    public mutating func clear() {
        writeIndex = 0
        count = 0
    }
}

// MARK: - Live Game Context & Hang Snapshot

public enum QualityTier: String, Equatable {
    case low
    case medium
    case high
    case ultra
}

public enum ThermalLevel: String, Equatable {
    case nominal
    case fair
    case serious
    case critical
}

public struct GameContext: Equatable {
    public var scene: String
    public var level: Int
    public var qualityTier: QualityTier
    public var memoryMB: Int
    public var thermalState: ThermalLevel

    public init(
        scene: String = "boot",
        level: Int = 0,
        qualityTier: QualityTier = .high,
        memoryMB: Int = 256,
        thermalState: ThermalLevel = .nominal
    ) {
        self.scene = scene
        self.level = level
        self.qualityTier = qualityTier
        self.memoryMB = memoryMB
        self.thermalState = thermalState
    }
}

public enum WatchdogState: String, Equatable {
    case healthy
    case hitch
    case softHang
    case fatalHang
}

public enum AppLifecycleState: String, Equatable {
    case active
    case backgrounded
    case debuggerPaused
}

public struct HangReport: Equatable {
    public let severity: WatchdogState
    public let detectedAt: Double
    public let stallDuration: Double
    public let context: GameContext
    public let breadcrumbs: [Breadcrumb]
    public let hitchCountSinceLaunch: Int

    public func serializeText() -> String {
        var lines: [String] = []
        lines.append("HANG_REPORT severity=\(severity.rawValue) detectedAt=\(String(format: "%.3f", detectedAt)) stall=\(String(format: "%.3f", stallDuration))s")
        lines.append("CONTEXT scene=\(context.scene) level=\(context.level) quality=\(context.qualityTier.rawValue) memoryMB=\(context.memoryMB) thermal=\(context.thermalState.rawValue) hitches=\(hitchCountSinceLaunch)")
        lines.append("BREADCRUMBS count=\(breadcrumbs.count)")
        for b in breadcrumbs {
            lines.append(String(format: "  [%.3f] (%@) %@ payload=%.2f", b.timestamp, b.category.rawValue, b.message, b.payload))
        }
        return lines.joined(separator: "\n")
    }

    public func serializeJSON() -> String {
        let crumbDicts: [[String: Any]] = breadcrumbs.map { b in
            [
                "timestamp": round(b.timestamp * 1000.0) / 1000.0,
                "category": b.category.rawValue,
                "message": b.message,
                "payload": round(b.payload * 1000.0) / 1000.0,
            ]
        }
        let payload: [String: Any] = [
            "severity": severity.rawValue,
            "detectedAt": round(detectedAt * 1000.0) / 1000.0,
            "stallDuration": round(stallDuration * 1000.0) / 1000.0,
            "hitchCountSinceLaunch": hitchCountSinceLaunch,
            "context": [
                "scene": context.scene,
                "level": context.level,
                "qualityTier": context.qualityTier.rawValue,
                "memoryMB": context.memoryMB,
                "thermalState": context.thermalState.rawValue,
            ],
            "breadcrumbs": crumbDicts,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}

// MARK: - Deterministic Hang Watchdog State Machine

public struct WatchdogConfig: Equatable {
    public let hitchThreshold: Double
    public let softHangThreshold: Double
    public let fatalHangThreshold: Double
    public let breadcrumbCapacity: Int

    public init(
        hitchThreshold: Double = 0.050,
        softHangThreshold: Double = 2.0,
        fatalHangThreshold: Double = 5.0,
        breadcrumbCapacity: Int = 32
    ) {
        self.hitchThreshold = max(0.016, hitchThreshold)
        self.softHangThreshold = max(self.hitchThreshold + 0.05, softHangThreshold)
        self.fatalHangThreshold = max(self.softHangThreshold + 0.1, fatalHangThreshold)
        self.breadcrumbCapacity = max(4, breadcrumbCapacity)
    }
}

public struct HangWatchdog {
    public let config: WatchdogConfig
    public private(set) var state: WatchdogState = .healthy
    public private(set) var lifecycle: AppLifecycleState = .active
    public private(set) var context: GameContext
    public private(set) var breadcrumbs: BreadcrumbRingBuffer

    public private(set) var lastHeartbeatTime: Double
    public private(set) var hitchCount: Int = 0
    public private(set) var softHangCount: Int = 0
    public private(set) var fatalHangCount: Int = 0
    public private(set) var maxObservedFrameGap: Double = 0.0

    private var softHangCapturedForCurrentStall: Bool = false
    private var fatalHangCapturedForCurrentStall: Bool = false

    public init(
        config: WatchdogConfig = WatchdogConfig(),
        initialContext: GameContext = GameContext(),
        startTime: Double = 0.0
    ) {
        self.config = config
        self.context = initialContext
        self.breadcrumbs = BreadcrumbRingBuffer(capacity: config.breadcrumbCapacity)
        self.lastHeartbeatTime = startTime
    }

    public mutating func updateContext(_ update: (inout GameContext) -> Void) {
        update(&context)
    }

    public mutating func addBreadcrumb(
        timestamp: Double,
        category: BreadcrumbCategory,
        message: String,
        payload: Double = 0.0
    ) {
        breadcrumbs.push(timestamp: timestamp, category: category, message: message, payload: payload)
    }

    /// Suspends or resumes hang timing so app backgrounding and debugger breaks never cause false positives.
    public mutating func setLifecycle(_ newState: AppLifecycleState, now: Double) {
        guard newState != lifecycle else { return }
        let oldState = lifecycle
        lifecycle = newState

        if newState == .active {
            // Resync baseline so time spent suspended never counts as a main-thread stall.
            lastHeartbeatTime = now
            if state == .hitch || state == .softHang {
                state = .healthy
            }
            softHangCapturedForCurrentStall = false
            fatalHangCapturedForCurrentStall = false
            breadcrumbs.push(timestamp: now, category: .lifecycle, message: "resumed_from_\(oldState.rawValue)", payload: 0.0)
        } else {
            breadcrumbs.push(timestamp: now, category: .lifecycle, message: "entered_\(newState.rawValue)", payload: 0.0)
        }
    }

    /// Called once per frame on the main thread.
    public mutating func recordHeartbeat(now: Double) {
        guard lifecycle == .active else {
            lastHeartbeatTime = now
            return
        }

        let gap = max(0.0, now - lastHeartbeatTime)
        if gap > maxObservedFrameGap {
            maxObservedFrameGap = gap
        }

        if gap > config.hitchThreshold && gap < config.softHangThreshold {
            hitchCount += 1
        }

        if state == .softHang {
            breadcrumbs.push(timestamp: now, category: .lifecycle, message: "recovered_from_soft_hang", payload: gap)
        }

        lastHeartbeatTime = now
        softHangCapturedForCurrentStall = false
        fatalHangCapturedForCurrentStall = false
        if state != .fatalHang {
            state = .healthy
        }
    }

    /// Called periodically from the background watchdog timer (e.g. every 100 ms).
    /// Returns a `HangReport` exactly once on entering `.softHang` and once on entering `.fatalHang`.
    @discardableResult
    public mutating func tickWatchdog(now: Double) -> HangReport? {
        guard lifecycle == .active else {
            return nil
        }

        let elapsed = max(0.0, now - lastHeartbeatTime)

        if elapsed >= config.fatalHangThreshold {
            state = .fatalHang
            if !fatalHangCapturedForCurrentStall {
                fatalHangCapturedForCurrentStall = true
                fatalHangCount += 1
                return makeReport(severity: .fatalHang, now: now, stallDuration: elapsed)
            }
            return nil
        }

        if elapsed >= config.softHangThreshold {
            state = .softHang
            if !softHangCapturedForCurrentStall {
                softHangCapturedForCurrentStall = true
                softHangCount += 1
                return makeReport(severity: .softHang, now: now, stallDuration: elapsed)
            }
            return nil
        }

        if elapsed > config.hitchThreshold {
            state = .hitch
            return nil
        }

        if state != .fatalHang {
            state = .healthy
        }
        return nil
    }

    /// Resets a latched `.fatalHang` state if the host process chooses to continue after capturing.
    public mutating func resetAfterFatal(now: Double) {
        state = .healthy
        lastHeartbeatTime = now
        softHangCapturedForCurrentStall = false
        fatalHangCapturedForCurrentStall = false
    }

    private func makeReport(severity: WatchdogState, now: Double, stallDuration: Double) -> HangReport {
        HangReport(
            severity: severity,
            detectedAt: now,
            stallDuration: stallDuration,
            context: context,
            breadcrumbs: breadcrumbs.orderedEntries(),
            hitchCountSinceLaunch: hitchCount
        )
    }
}
