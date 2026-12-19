import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
func near(_ a: Double, _ b: Double, _ e: Double = 1e-9) -> Bool { abs(a - b) < e }

let p = KnockbackParams()
let lo = V2(-1000, -1000), hi = V2(1000, 1000)          // open field unless a test says otherwise

func fly(_ b: inout Body, dt: Double, arenaMin: V2 = lo, arenaMax: V2 = hi, maxTime: Double = 20, params: KnockbackParams = p) -> Double {
    var t = 0.0
    while b.state != .free && t < maxTime { b.update(dt: dt, arenaMin: arenaMin, arenaMax: arenaMax, params: params); t += dt }
    return t
}

// 1. launch speed: base + growth * damage, divided by weight
var a = Body(pos: V2(0, 0), damage: 100)
check(near(a.launchSpeed(p), 11) && near(Body(pos: V2(0, 0), weight: 2, damage: 100).launchSpeed(p), 5.5), "launch speed is (6 + 0.05 * damage) / weight: 11 and 5.5")

// 2. farther with more damage, less far when heavy
func distance(damage: Double, weight: Double = 1, dt: Double = 1.0 / 240) -> Double {
    var b = Body(pos: V2(0, 0), weight: weight, damage: damage)
    b.hit(direction: V2(1, 0), params: p)
    _ = fly(&b, dt: dt)
    return b.pos.x
}
check(distance(damage: 0) < distance(damage: 50) && distance(damage: 50) < distance(damage: 150), "more damage flies farther")
check(distance(damage: 100, weight: 2) < distance(damage: 100, weight: 1), "a heavier body flies less far")

// 3. drag distance = (v0 - stopSpeed) / drag
check(near(distance(damage: 100), (11 - 0.5) / 3, 0.03), "distance with exponential drag is (v0 - stop) / drag = 3.5")

// 4. frame-rate independence
check(near(distance(damage: 100, dt: 1.0 / 60), distance(damage: 100, dt: 1.0 / 240), 0.1), "flight distance at 60 and 240 Hz agrees within 0.1")

// 5. direction need not be normalised
var u = Body(pos: V2(0, 0), damage: 100), v = Body(pos: V2(0, 0), damage: 100)
u.hit(direction: V2(3, 4), params: p); v.hit(direction: V2(0.6, 0.8), params: p)
check(near(u.vel.x + u.vel.y, 0) && { _ = fly(&u, dt: 1.0 / 120); _ = fly(&v, dt: 1.0 / 120); return near(u.pos.x, v.pos.x) && near(u.pos.y, v.pos.y) }(), "a non-unit direction gives the same launch as a unit one")

// 6. hit-stop freezes first, applies velocity after, and changes time but not distance
var h = Body(pos: V2(5, 5), damage: 100)
h.hit(direction: V2(1, 0), params: p)
for _ in 0..<4 { h.update(dt: 0.01, arenaMin: lo, arenaMax: hi, params: p) }          // 0.04 s of 0.08
check(h.pos.x == 5 && h.state == .hitStop, "during hit-stop the victim does not move")
for _ in 0..<5 { h.update(dt: 0.01, arenaMin: lo, arenaMax: hi, params: p) }          // past 0.08 s
check(h.state == .launched && h.vel.x > 10, "after hit-stop the stored velocity is applied")
var noStop = p; noStop.hitStop = 0
var n = Body(pos: V2(5, 5), damage: 100); n.hit(direction: V2(1, 0), params: noStop)
var w = Body(pos: V2(5, 5), damage: 100); w.hit(direction: V2(1, 0), params: p)
let tn = fly(&n, dt: 1.0 / 240, params: noStop), tw = fly(&w, dt: 1.0 / 240)
check(near(n.pos.x, w.pos.x, 0.05) && tw > tn + 0.07, "hit-stop adds time (about 0.08 s) but not distance")

// 7. wall bounce
let wallLo = V2(0, -1000), wallHi = V2(1000, 1000)
var b = Body(pos: V2(1, 0), damage: 100)
b.hit(direction: V2(-1, 0), params: p)
var sawBounce = false, speedAfter = 0.0, speedBefore = 0.0
for _ in 0..<2000 {
    let before = b.bounces
    speedBefore = b.vel.length
    b.update(dt: 1.0 / 240, arenaMin: wallLo, arenaMax: wallHi, params: p)
    if b.bounces > before { sawBounce = true; speedAfter = b.pendingVel.length; break }
}
check(sawBounce && b.pendingVel.x > 0 && near(speedAfter, 0.7 * speedBefore, 0.1 * speedBefore * 0.7), "a fast hit reflects off the wall and keeps about 70% of its speed")

// 8. slow hit does not bounce, it just stops at the wall
var s = Body(pos: V2(1, 0), damage: 0)                      // speed 6 * drag decay: below bounceMinSpeed by the time it arrives
s.hit(direction: V2(-1, 0), params: p)
var slowP = p; slowP.bounceMinSpeed = 7
_ = fly(&s, dt: 1.0 / 240, arenaMin: wallLo, arenaMax: wallHi, params: slowP)
check(s.pos.x == 0 && s.bounces == 0 && s.state == .free, "below bounceMinSpeed the victim stops at the wall without bouncing")

// 9. bounce cap and the victim becomes free again
var c = Body(pos: V2(5, 0), damage: 300)                    // very fast
c.hit(direction: V2(1, 0), params: p)
var maxSeen = 0
let box0 = V2(0, -1000), box1 = V2(10, 1000)
var t = 0.0
while c.state != .free && t < 20 { c.update(dt: 1.0 / 240, arenaMin: box0, arenaMax: box1, params: p); maxSeen = max(maxSeen, c.bounces); t += 1.0 / 240 }
check(maxSeen <= p.maxBounces && c.state == .free && t < 20, "bounces are capped and the victim becomes free again")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
