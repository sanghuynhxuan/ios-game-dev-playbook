import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
func near(_ a: Double, _ b: Double, _ e: Double = 1e-9) -> Bool { abs(a - b) < e }

// 1. basic tween and delay
let tw = Tween(from: 0, to: 10, duration: 2, delay: 1)
check(tw.value(at: 0) == 0 && tw.value(at: 1) == 0 && near(tw.value(at: 2), 5) && tw.value(at: 3) == 10 && tw.value(at: 99) == 10, "delay holds the start value, then linear to the end, then holds")

// 2. repeat
let rep = Tween(from: 0, to: 1, duration: 1, repeatCount: 3)
check(near(rep.value(at: 1.25), 0.25) && near(rep.value(at: 2.5), 0.5) && rep.value(at: 3) == 1 && near(rep.totalDuration, 3), "repeat restarts from `from` each cycle and lands on `to`")

// 3. yoyo
let yo = Tween(from: 0, to: 10, duration: 1, repeatCount: 4, yoyo: true)
check(near(yo.value(at: 1.25), 7.5) && near(yo.value(at: 2.25), 2.5), "yoyo plays odd cycles backwards")
check(yo.value(at: 4) == 0 && yo.value(at: 50) == 0, "an even number of yoyo cycles ends back at `from`")

// 4. infinite repeat
let inf = Tween(from: 0, to: 1, duration: 2, repeatCount: 0, yoyo: true)
check(inf.totalDuration == .infinity && near(inf.value(at: 1000.5), 0.25), "repeatCount 0 loops forever (yoyo at t=1000.5 is 0.25)")

// 5. easing is applied to progress
let q = Tween(from: 0, to: 1, duration: 1, ease: .quadIn)
check(near(q.value(at: 0.5), 0.25), "ease is applied to progress (quadIn at half time is 0.25)")

// 6. timeline sequencing and parallel
var tl = Timeline()
tl.append("x", Tween(from: 0, to: 100, duration: 1))                 // 0..1
tl.parallel("alpha", Tween(from: 0, to: 1, duration: 0.5))          // 0..0.5 together with x
tl.wait(0.5)                                                         // gap 1..1.5
tl.mark("landed")                                                    // at 1.5
tl.append("x", Tween(from: 100, to: 0, duration: 2, ease: .quadOut)) // 1.5..3.5
check(near(tl.duration, 3.5) && tl.tracks[1].start == 0 && tl.tracks[2].start == 1.5, "append runs after, parallel starts together, wait leaves a gap")
let s05 = tl.sample(at: 0.5), s12 = tl.sample(at: 1.2), s25 = tl.sample(at: 2.5)
check(near(s05["x"]!, 50) && near(s05["alpha"]!, 1) && near(s12["x"]!, 100) && near(s25["x"]!, 100 * (1 - 0.75), 1e-9), "sampling mid-timeline gives the right value for every key")

// 7. seek equals stepping
var player = TimelinePlayer(tl)
for _ in 0..<150 { _ = player.update(dt: 1.0 / 60) }               // 2.5 s
let stepped = tl.sample(at: player.time)["x"]!
var p2 = TimelinePlayer(tl); p2.seek(to: 2.5)
check(near(stepped, p2.timeline.sample(at: p2.time)["x"]!, 1e-9) && near(player.time, 2.5, 1e-9), "seeking to 2.5 s equals playing there frame by frame")
func xAt(_ dt: Double) -> Double { var p = TimelinePlayer(tl); for _ in 0..<Int((2.0 / dt).rounded()) { _ = p.update(dt: dt) }; return tl.sample(at: p.time)["x"]! }
check(near(xAt(1.0 / 30), xAt(1.0 / 144), 1e-6), "30 Hz and 144 Hz give the same value at t = 2.0")

// 8. markers fire once, in order, never on seek, and not at all backwards
var fired: [String] = []
var mp = TimelinePlayer(tl)
for _ in 0..<300 { fired += mp.update(dt: 1.0 / 60) }
check(fired == ["landed"] && mp.isFinished, "the marker fires exactly once and the timeline finishes")
var sp = TimelinePlayer(tl); sp.seek(to: 3)
check(sp.update(dt: 0.01).isEmpty && TimelinePlayer(tl).timeline.markers.count == 1, "seeking past a marker does not fire it")
var rv = TimelinePlayer(tl); rv.seek(to: 3.5); rv.speed = -1
var back = 0.0
while !rv.isFinished { _ = rv.update(dt: 0.1); back += 0.1 }
check(near(rv.time, 0) && back > 3.4 && back < 3.7, "speed -1 plays in reverse and stops at 0")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
