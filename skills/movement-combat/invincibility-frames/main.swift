import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

let player = HurtConfig()                       // 1.0 s of i-frames
var enemyCfg = HurtConfig(); enemyCfg.iframeDuration = 0   // enemies can be comboed
let dt = 1.0 / 60

// 1-3. first hit lands, second inside i-frames is ignored, a hit after expiry lands
var p = Hurtable(hp: 100)
check(p.receive(Hit(damage: 10), cfg: player) == 10 && p.hp == 90 && p.invulnerable, "first hit deals damage and starts i-frames")
for _ in 0..<30 { p.update(dt: dt) }            // 0.5 s
check(p.receive(Hit(damage: 10), cfg: player) == nil && p.hp == 90, "hit inside i-frames is ignored")
for _ in 0..<40 { p.update(dt: dt) }            // 1.17 s total
check(!p.invulnerable && p.receive(Hit(damage: 10), cfg: player) == 10, "hit after i-frames expire lands")

// 4. 100 overlapping hits in one frame: only one lands
var q = Hurtable(hp: 100)
var landed = 0
for _ in 0..<100 { if q.receive(Hit(damage: 5), cfg: player) != nil { landed += 1 } }
check(landed == 1 && q.hp == 95, "100 hits in one frame deal damage once")

// 5. invulnerability sources use max, never shorten
var g = Hurtable(hp: 10)
g.grantInvulnerability(0.8); g.grantInvulnerability(0.2)
var remaining = 0.0
for _ in 0..<60 { if g.invulnerable { remaining += dt }; g.update(dt: dt) }
check(abs(remaining - 0.8) < 0.02, "a shorter grant does not shorten the longer one")

// 6. flicker toggles about 2 * flickerHz times per second and ends visible
var f = Hurtable(hp: 10); f.grantInvulnerability(1.0)
var toggles = 0, prev = f.isVisible(cfg: player)
for _ in 0..<60 {
    f.update(dt: dt)
    let v = f.isVisible(cfg: player)
    if v != prev { toggles += 1 }
    prev = v
}
check(abs(toggles - 20) <= 2 && f.isVisible(cfg: player), "flicker toggles about 20 times in 1 s at 10 Hz and ends visible")

// 7. hit-stun blocks actions, then releases
var s = Hurtable(hp: 50)
s.receive(Hit(damage: 1, hitstun: 0.3), cfg: enemyCfg)
check(!s.canAct, "victim cannot act during hit-stun")
for _ in 0..<19 { s.update(dt: dt) }            // 0.317 s
check(s.canAct, "victim can act after the stun time")

// 8. combo scaling: damage by hit number, non-increasing, floored
var e = Hurtable(hp: 1000)
var dmg: [Double] = []
for _ in 0..<9 { dmg.append(e.receive(Hit(damage: 10, hitstun: 0.5), cfg: enemyCfg) ?? -1); e.update(dt: 0.1) }
check(dmg.prefix(3).elementsEqual([10, 10, 8.5]), "chain damage is 10, 10, 8.5, ...")
check(zip(dmg, dmg.dropFirst()).allSatisfy { $0 >= $1 } && abs(dmg.last! - 3) < 1e-9, "scaling never increases and floors at 30%")

// 9. chain resets after recovery
var r = Hurtable(hp: 1000)
r.receive(Hit(damage: 10, hitstun: 0.2), cfg: enemyCfg)
r.receive(Hit(damage: 10, hitstun: 0.2), cfg: enemyCfg)
for _ in 0..<30 { r.update(dt: dt) }            // recovered
check(r.receive(Hit(damage: 10, hitstun: 0.2), cfg: enemyCfg) == 10, "a hit after recovery is full damage again")

// 10. stun scaling shrinks the later stuns
var t = Hurtable(hp: 1000)
t.receive(Hit(damage: 1, hitstun: 1.0), cfg: enemyCfg)
for _ in 0..<57 { t.update(dt: dt) }            // 0.05 s left, still stunned
let chainAtLateHit = t.chain
check(chainAtLateHit == 1, "chain counter holds while stunned")
var u = Hurtable(hp: 1000)
for _ in 0..<12 { u.receive(Hit(damage: 1, hitstun: 1.0), cfg: enemyCfg); u.update(dt: 0.9) }
var u2 = u; var stunLeft = 0.0
while !u2.canAct { u2.update(dt: dt); stunLeft += dt }
check(stunLeft < 0.45, "deep in a chain the stun is capped at 40% of base so the combo can end")

// 11. expiry time is frame-rate independent (within one frame)
func iframeSeconds(_ step: Double) -> Double {
    var h = Hurtable(hp: 10); h.receive(Hit(damage: 1), cfg: player)
    var n = 0.0
    while h.invulnerable { h.update(dt: step); n += step }
    return n
}
check(abs(iframeSeconds(1.0 / 30) - iframeSeconds(1.0 / 144)) < 1.0 / 30 + 1e-9, "i-frame expiry agrees across 30 and 144 Hz")

// 12. death
var d = Hurtable(hp: 5)
d.receive(Hit(damage: 50), cfg: enemyCfg)
check(d.hp == 0 && d.isDead && d.receive(Hit(damage: 1), cfg: enemyCfg) == nil && !d.canAct, "hp clamps at 0 and the dead take no hits")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
