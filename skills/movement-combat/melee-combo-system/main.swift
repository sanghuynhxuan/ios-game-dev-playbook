import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
func near(_ a: Double, _ b: Double, _ e: Double) -> Bool { abs(a - b) < e }

func moves(hitOnly: Bool = false) -> ComboConfig {
    ComboConfig(moves: [
        ComboMove(name: "slash 1", startup: 0.10, active: 0.10, recovery: 0.25, cancelFrom: 0.20, cancelTo: 0.38, requiresHit: hitOnly),
        ComboMove(name: "slash 2", startup: 0.10, active: 0.10, recovery: 0.25, cancelFrom: 0.20, cancelTo: 0.38),
        ComboMove(name: "finisher", startup: 0.15, active: 0.12, recovery: 0.40, cancelFrom: 0.27, cancelTo: 0.27),
    ])
}

typealias Log = [(t: Double, e: ComboEvent)]

func sim(_ cfg: ComboConfig, seconds: Double, dt: Double = 1.0 / 240, attacks: [Double] = [], dodges: [Double] = [], hits: [Double] = [],
         everyFrame: Bool = false) -> Log {
    var s = ComboState(), t = 0.0, log: Log = []
    var a = attacks.sorted(), d = dodges.sorted(), h = hits.sorted()
    while t < seconds {
        var pa = everyFrame, pd = false
        while let x = a.first, x <= t + 1e-9 { pa = true; a.removeFirst() }
        while let x = d.first, x <= t + 1e-9 { pd = true; d.removeFirst() }
        while let x = h.first, x <= t + 1e-9 { s.registerHit(); h.removeFirst() }
        for e in s.update(dt: dt, attack: pa, dodge: pd, cfg: cfg) { log.append((t, e)) }
        t += dt
    }
    return log
}
func starts(_ l: Log) -> [(Double, Int)] { l.compactMap { if case .started(let i) = $0.e { return ($0.t, i) } else { return nil } } }

let cfg = moves()

// 1. a clean three hit chain
let chain = starts(sim(cfg, seconds: 1.4, attacks: [0, 0.25, 0.50]))
check(chain.map { $0.1 } == [0, 1, 2] && near(chain[1].0, 0.25, 0.01) && near(chain[2].0, 0.50, 0.02), "presses at 0, 0.25 and 0.50 s chain moves 0, 1, 2 at those times")

// 2. an early press is buffered and fires exactly when the window opens
let early = starts(sim(cfg, seconds: 1, attacks: [0, 0.10]))
check(early.map { $0.1 } == [0, 1] && near(early[1].0, 0.20, 0.01), "a press at 0.10 s waits for the window and starts move 1 at 0.20 s, not before")

// 3. too early (buffer runs out before the window) is lost
let tooEarly = sim(cfg, seconds: 1, attacks: [0, 0.02])
check(starts(tooEarly).map { $0.1 } == [0] && tooEarly.contains { $0.e == .ended(0) }, "a press at 0.02 s expires before the window opens: no chain, move 0 ends")

// 4. press after the window closed: buffered until the move ends, then a NEW combo starts
let late = sim(cfg, seconds: 1, attacks: [0, 0.40])
let lateStarts = starts(late)
check(lateStarts.map { $0.1 } == [0, 0] && near(lateStarts[1].0, 0.45, 0.01), "a press after the window (0.40 s) starts a fresh combo when move 0 ends at 0.45 s")

// 5. mashing never skips a move and never starts two in one frame
let mash = starts(sim(cfg, seconds: 3, attacks: [], everyFrame: true))
var consecutive = true, distinct = true
for k in 1..<mash.count {
    let prev = mash[k - 1].1, cur = mash[k].1
    if cur != (prev + 1) % 3 { consecutive = false }
    if mash[k].0 <= mash[k - 1].0 { distinct = false }
}
check(mash.count >= 6 && consecutive && distinct, "mashing every frame gives 0,1,2,0,1,2,... one move per window, nothing skipped")

// 6. the finisher has no follow up: pressing during it only queues a new combo
let fin = starts(sim(cfg, seconds: 1.6, attacks: [0, 0.25, 0.50, 0.7, 0.8, 0.9, 1.1]))
check(fin.map { $0.1 } == [0, 1, 2, 0] && near(fin[3].0, 1.17, 0.02), "presses during the finisher do not chain; one still buffered when it ends (1.17 s) starts a new combo")

// 7. hit-only cancel
let hitCfg = moves(hitOnly: true)
let miss = starts(sim(hitCfg, seconds: 1, attacks: [0, 0.25]))   // press expires at 0.40, before move 0 ends
let connect = starts(sim(hitCfg, seconds: 1, attacks: [0, 0.25], hits: [0.12]))
check(miss.map { $0.1 } == [0] && connect.map { $0.1 } == [0, 1], "a hit-only cancel is refused on a whiff and allowed after the move connects")

// 8. dodge cancel: not in startup/active, yes in recovery
let dodgeEarly = sim(cfg, seconds: 0.6, attacks: [0], dodges: [0.1])
let dodgeLate = sim(cfg, seconds: 0.6, attacks: [0], dodges: [0.3])
check(!dodgeEarly.contains { if case .dodgeCancelled = $0.e { return true } else { return false } }
      && dodgeLate.contains { $0.e == .dodgeCancelled(0) }, "dodge is ignored during startup and active frames, cancels recovery")

// 9. a dodge cancel clears the buffer (no instant re-attack)
let afterDodge = starts(sim(cfg, seconds: 1, attacks: [0, 0.39], dodges: [0.40]))
check(afterDodge.map { $0.1 } == [0], "a dodge cancel also drops any buffered attack")

// 10. frame-rate independence
let a60 = starts(sim(cfg, seconds: 1.4, dt: 1.0 / 60, attacks: [0, 0.10, 0.50]))
let a144 = starts(sim(cfg, seconds: 1.4, dt: 1.0 / 144, attacks: [0, 0.10, 0.50]))
check(a60.map { $0.1 } == a144.map { $0.1 } && zip(a60, a144).allSatisfy { near($0.0, $1.0, 1.0 / 60 + 1e-9) }, "the same inputs give the same moves at 60 and 144 Hz (timing within one 60 Hz frame)")

// 11. ended event arrives at the full move length
let solo = sim(cfg, seconds: 1, attacks: [0])
check(solo.contains { $0.e == .ended(0) && near($0.t, 0.45, 0.01) }, "an uninterrupted move reports ended(0) at 0.45 s")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
