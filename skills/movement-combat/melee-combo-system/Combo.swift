import Foundation

/// One attack in a chain. Times are seconds since the move started.
struct ComboMove {
    var name: String
    var startup: Double
    var active: Double
    var recovery: Double
    var cancelFrom: Double        // the next attack may begin from here...
    var cancelTo: Double          // ...until here
    var requiresHit = false       // cancel only if this move connected ("gatling")

    var total: Double { startup + active + recovery }
}

struct ComboConfig {
    var moves: [ComboMove]
    var bufferTime = 0.15         // an attack press is remembered this long
}

enum ComboEvent: Equatable {
    case started(Int)             // move index began
    case ended(Int)               // move ran its full length with no follow-up
    case dodgeCancelled(Int)      // a dodge interrupted the recovery
}

struct ComboState {
    private(set) var index: Int?          // nil when idle
    private(set) var time = 0.0           // seconds since the current move started
    private(set) var buffer = 0.0
    private(set) var hitConnected = false

    mutating func registerHit() { hitConnected = true }

    private mutating func start(_ i: Int) { index = i; time = 0; hitConnected = false; buffer = 0 }

    mutating func update(dt: Double, attack: Bool, dodge: Bool, cfg: ComboConfig) -> [ComboEvent] {
        var events: [ComboEvent] = []
        buffer = attack ? cfg.bufferTime : max(0, buffer - dt)

        if let i = index {
            time += dt
            let m = cfg.moves[i]

            // dodge may cancel recovery, never startup or active frames
            if dodge, time >= m.startup + m.active {
                events.append(.dodgeCancelled(i)); index = nil; buffer = 0
                return events
            }
            // buffered attack becomes the next move the moment the window opens (at most one move per frame)
            let canCancel = time >= m.cancelFrom && time <= m.cancelTo && (!m.requiresHit || hitConnected)
            if buffer > 0, canCancel, i + 1 < cfg.moves.count {
                start(i + 1)
                events.append(.started(i + 1))
                return events
            }
            if time >= m.total { events.append(.ended(i)); index = nil }
        }

        if index == nil, buffer > 0 {            // idle (or just finished): a pending press starts a new combo
            start(0)
            events.append(.started(0))
        }
        return events
    }
}
