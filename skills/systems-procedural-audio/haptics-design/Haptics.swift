import Foundation

// 1. Pattern description as plain data. It mirrors CoreHaptics (CHHapticEvent with intensity and sharpness
//    parameters) so a thin adapter can turn it into CHHapticPattern, but nothing here imports CoreHaptics.

enum HapticKind { case transient, continuous }
struct HapticEvent { let kind: HapticKind; let time: Double; let duration: Double; let intensity: Double; let sharpness: Double }
struct HapticPattern { let name: String; let events: [HapticEvent]
    var length: Double { events.map { $0.time + max($0.duration, 0.0) }.max() ?? 0 } }

enum GameEvent: CaseIterable { case uiTap, coin, hit, heavyHit, explosion, levelUp, error, rumbleEngine }
enum Category { case ui, feedback, combat, ambient }

struct EventRule {
    let pattern: HapticPattern
    let category: Category
    let priority: Int                 // 1 low ... 4 critical
    let minInterval: Double           // seconds between two of this same event
}

func transient(_ t: Double, _ i: Double, _ s: Double) -> HapticEvent { HapticEvent(kind: .transient, time: t, duration: 0, intensity: i, sharpness: s) }
func cont(_ t: Double, _ d: Double, _ i: Double, _ s: Double) -> HapticEvent { HapticEvent(kind: .continuous, time: t, duration: d, intensity: i, sharpness: s) }

/// Design table: one row per game event. Starting values, tune on a real device.
let rules: [GameEvent: EventRule] = [
    .uiTap:        EventRule(pattern: HapticPattern(name: "uiTap", events: [transient(0, 0.4, 0.8)]), category: .ui, priority: 1, minInterval: 0.05),
    .coin:         EventRule(pattern: HapticPattern(name: "coin", events: [transient(0, 0.5, 0.9), transient(0.06, 0.35, 0.9)]), category: .feedback, priority: 1, minInterval: 0.15),
    .hit:          EventRule(pattern: HapticPattern(name: "hit", events: [transient(0, 0.7, 0.5)]), category: .combat, priority: 3, minInterval: 0.08),
    .heavyHit:     EventRule(pattern: HapticPattern(name: "heavyHit", events: [transient(0, 1.0, 0.3), cont(0.02, 0.18, 0.6, 0.2)]), category: .combat, priority: 3, minInterval: 0.25),
    .explosion:    EventRule(pattern: HapticPattern(name: "explosion", events: [transient(0, 1.0, 0.2), cont(0.03, 0.5, 0.8, 0.1), transient(0.35, 0.5, 0.3)]), category: .combat, priority: 4, minInterval: 0.4),
    .levelUp:      EventRule(pattern: HapticPattern(name: "levelUp", events: [transient(0, 0.5, 0.6), transient(0.12, 0.7, 0.7), transient(0.24, 1.0, 0.9)]), category: .feedback, priority: 3, minInterval: 1.0),
    .error:        EventRule(pattern: HapticPattern(name: "error", events: [transient(0, 0.8, 0.4), transient(0.1, 0.8, 0.4)]), category: .ui, priority: 2, minInterval: 0.3),
    .rumbleEngine: EventRule(pattern: HapticPattern(name: "rumbleEngine", events: [cont(0, 1.0, 0.25, 0.1)]), category: .ambient, priority: 1, minInterval: 1.5),
]

enum UserSetting: Double { case off = 0, low = 0.5, medium = 0.75, high = 1.0 }

/// Scale intensity by the user setting; sharpness is left alone. Values stay in 0...1.
func scaled(_ p: HapticPattern, by k: Double) -> HapticPattern {
    HapticPattern(name: p.name, events: p.events.map { HapticEvent(kind: $0.kind, time: $0.time, duration: $0.duration, intensity: min(1, max(0, $0.intensity * k)), sharpness: $0.sharpness) })
}

// 2. Pure logic scheduler. Time is passed in, so tests are exact.

struct Scheduler {
    var setting: UserSetting = .high
    var lowPowerMode = false
    var globalPerSecond = 10              // hard cap on patterns per second
    var categoryPerSecond: [Category: Int] = [.ui: 6, .feedback: 4, .combat: 8, .ambient: 1]
    private var lastPlayed: [GameEvent: Double] = [:]
    private var history: [(time: Double, category: Category)] = []
    private(set) var dropped = 0, played = 0

    init() {}

    /// Returns the pattern to play now, or nil if suppressed. Never plays two patterns at the same instant for the same event.
    mutating func request(_ e: GameEvent, at now: Double) -> HapticPattern? {
        guard let rule = rules[e], setting != .off else { return nil }
        history.removeAll { now - $0.time >= 1.0 }
        let factor = lowPowerMode ? 0.5 : 1.0
        let globalCap = max(1, Int(Double(globalPerSecond) * factor))
        let catCap = max(1, Int(Double(categoryPerSecond[rule.category] ?? 1) * factor))
        if let last = lastPlayed[e], now - last < rule.minInterval { dropped += 1; return nil }
        if history.count >= globalCap { dropped += 1; return nil }
        // priority 3 and 4 may exceed their category cap (a hit must be felt), never the global cap
        if rule.priority < 3 && history.filter({ $0.category == rule.category }).count >= catCap { dropped += 1; return nil }
        lastPlayed[e] = now; history.append((now, rule.category)); played += 1
        return scaled(rule.pattern, by: setting.rawValue)
    }
}
