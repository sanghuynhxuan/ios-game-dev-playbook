import Foundation

var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

// table sanity
check(GameEvent.allCases.allSatisfy { rules[$0] != nil }, "every game event has a haptic rule")
check(rules.values.allSatisfy { $0.pattern.events.allSatisfy { (0...1).contains($0.intensity) && (0...1).contains($0.sharpness) } }, "all intensity and sharpness values are in 0...1")
check(rules.values.allSatisfy { $0.pattern.length <= 1.0 }, "every pattern is 1 second or shorter")
check(rules[.explosion]!.pattern.length > rules[.heavyHit]!.pattern.length && rules[.heavyHit]!.pattern.length > rules[.hit]!.pattern.length, "bigger events are longer: explosion > heavyHit > hit")
check(rules[.explosion]!.priority > rules[.coin]!.priority, "explosion outranks coin")

// intensity scaling
let full = rules[.levelUp]!.pattern
let half = scaled(full, by: 0.5)
check(zip(full.events, half.events).allSatisfy { abs($1.intensity - $0.intensity * 0.5) < 1e-12 && $1.sharpness == $0.sharpness && $1.time == $0.time }, "scaling halves intensity, keeps sharpness and timing")
check(scaled(full, by: 3).events.allSatisfy { $0.intensity <= 1 }, "scaling never exceeds 1.0")
var s = Scheduler(); s.setting = .low
check(s.request(.hit, at: 0)!.events[0].intensity == 0.35, "user setting low: hit 0.7 becomes 0.35")
var off = Scheduler(); off.setting = .off
check(off.request(.hit, at: 0) == nil && off.request(.explosion, at: 1) == nil, "setting off suppresses everything")

// rate limiting: coin spam at 60 fps for 5 seconds
var sp = Scheduler(); var coinPlays = 0
for f in 0..<300 { if sp.request(.coin, at: Double(f) / 60) != nil { coinPlays += 1 } }
check(coinPlays <= 5 * 4 && coinPlays >= 5 * 3, "coin spam 300 requests in 5 s plays \(coinPlays), held to the feedback cap of 4 per second")

// mixed spam: everything every frame for 3 s must obey the global cap of 10 per second
var mix = Scheduler(); var times: [Double] = []
for f in 0..<180 { let t = Double(f) / 60; for e in GameEvent.allCases { if mix.request(e, at: t) != nil { times.append(t) } } }
var worst = 0
for t in times { worst = max(worst, times.filter { $0 >= t && $0 < t + 1 }.count) }
check(worst <= 10, "any 1 second window has at most 10 patterns (worst \(worst))")
check(mix.dropped > mix.played, "most of a worst case spam is dropped (\(mix.dropped) dropped, \(mix.played) played)")

// priority: a hit still plays when UI category is saturated
var pr = Scheduler()
for i in 0..<6 { _ = pr.request(.uiTap, at: 0.1 * Double(i) * 0.9) }
let uiCount = pr.played
check(pr.request(.hit, at: 0.55) != nil, "a hit plays even after \(uiCount) ui taps (priority 3 skips the category cap)")

// low power halves budgets
var lp = Scheduler(); lp.lowPowerMode = true; var lpTimes = 0
for f in 0..<60 { for e in GameEvent.allCases { if lp.request(e, at: Double(f) / 60) != nil { lpTimes += 1 } } }
check(lpTimes <= 5, "low power mode: at most 5 patterns in the first second (\(lpTimes))")

// determinism
func run() -> [String] { var d = Scheduler(); var out: [String] = []
    for f in 0..<240 { let t = Double(f) / 60; for e in [GameEvent.hit, .coin, .uiTap] where d.request(e, at: t) != nil { out.append("\(f):\(e)") } }
    return out }
check(run() == run(), "same request sequence gives the same plays")
if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
