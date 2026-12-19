import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
let cfg = CameraConfig()
let still = Vec2(0, 0)

// 1. dead zone: small wobbles do not move the camera
var cam = Camera2D(center: Vec2(40, 7))
for i in 0..<120 {
    let wob = sin(Double(i) * 0.3) * 0.8                      // within +-1.0
    cam.update(dt: 1.0 / 60, target: Vec2(40 + wob, 7 + wob * 0.5), targetVelocity: still, cfg: cfg)
}
check(abs(cam.center.x - 40) < 1e-12 && abs(cam.center.y - 7) < 1e-12, "target inside the dead zone: camera does not move")

// 2. leaving the dead zone: camera follows, target stays near the zone edge
var run = Camera2D(center: Vec2(10, 7))
var maxLag = 0.0
for i in 0..<600 {
    let x = 10 + 6.0 * Double(i) / 60                         // runs right at 6 u/s for 10 s
    run.update(dt: 1.0 / 60, target: Vec2(x, 7), targetVelocity: Vec2(6, 0), cfg: cfg)
    if i > 300 { maxLag = max(maxLag, abs(x - run.center.x)) }
}
check(maxLag < cfg.deadZoneHalf.x + 1.5 + cfg.lookAheadDistance, "running target stays within dead zone plus smoothing lag of the centre")
check(run.center.x > 50, "camera really travelled with the target")

// 3. frame-rate independence of the smoothing
func after(_ dt: Double) -> Double {
    var c = Camera2D(center: Vec2(20, 7))
    for _ in 0..<Int((0.5 / dt).rounded()) { c.update(dt: dt, target: Vec2(30, 7), targetVelocity: still, cfg: cfg) }
    return c.center.x
}
check(abs(after(1.0 / 60) - after(1.0 / 240)) < 0.01, "after 0.5 s the camera is at the same place at 60 and 240 Hz")

// 4. bounds: the view never leaves the level
var edge = Camera2D(center: Vec2(40, 7))
var inside = true
for i in 0..<600 {
    let t = Vec2(-30 + Double(i) * 0.5, 30)                   // target way outside the level
    edge.update(dt: 1.0 / 60, target: t, targetVelocity: Vec2(30, 0), cfg: cfg)
    let c = edge.center
    if c.x - cfg.viewHalf.x < cfg.boundsMin.x - 1e-9 || c.x + cfg.viewHalf.x > cfg.boundsMax.x + 1e-9 ||
       c.y - cfg.viewHalf.y < cfg.boundsMin.y - 1e-9 || c.y + cfg.viewHalf.y > cfg.boundsMax.y + 1e-9 { inside = false }
}
check(inside && abs(edge.center.y - (cfg.boundsMax.y - cfg.viewHalf.y)) < 1e-9, "view rectangle stays inside the level bounds, pinned at the top edge")

// 5. tiny level: centred
var tiny = cfg; tiny.boundsMax = Vec2(10, 6)
var tc = Camera2D(center: Vec2(0, 0))
tc.update(dt: 1.0 / 60, target: Vec2(3, 3), targetVelocity: still, cfg: tiny)
check(abs(tc.center.x - 5) < 1e-12 && abs(tc.center.y - 3) < 1e-12, "a level smaller than the view is centred")

// 6. look-ahead follows velocity direction and returns to zero
var la = Camera2D(center: Vec2(40, 7))
for _ in 0..<120 { la.update(dt: 1.0 / 60, target: Vec2(40, 7), targetVelocity: Vec2(6, 0), cfg: cfg) }
let right = la.lookAhead
for _ in 0..<120 { la.update(dt: 1.0 / 60, target: Vec2(40, 7), targetVelocity: Vec2(-6, 0), cfg: cfg) }
let left = la.lookAhead
for _ in 0..<300 { la.update(dt: 1.0 / 60, target: Vec2(40, 7), targetVelocity: still, cfg: cfg) }
check(right > 2.0 && right <= cfg.lookAheadDistance && left < -2.0 && abs(la.lookAhead) < 0.01, "look-ahead leans right, left, and settles to zero (and never exceeds the max)")

// 6b. smoothNoise is smooth and bounded
var maxN = 0.0, maxStep = 0.0, prev = smoothNoise(0, seed: 1)
for i in 1..<20000 {
    let v = smoothNoise(Double(i) * 0.01, seed: 1)
    maxN = max(maxN, abs(v)); maxStep = max(maxStep, abs(v - prev)); prev = v
}
check(maxN <= 1 && maxStep < 0.05, "noise stays within -1...1 and changes smoothly")

// 7. shake: zero without trauma, bounded by trauma^2 * max, decays to zero
var sh = Camera2D(center: Vec2(40, 7))
check(sh.shakeOffset(cfg).x == 0 && sh.shakeOffset(cfg).y == 0, "no trauma, no shake")
sh.addTrauma(0.6); sh.addTrauma(0.9)
check(sh.trauma == 1, "trauma is capped at 1")
var worst = 0.0, ok = true
var t = 0.0
while sh.trauma > 0 {
    sh.update(dt: 1.0 / 60, target: Vec2(40, 7), targetVelocity: still, cfg: cfg)
    let o = sh.shakeOffset(cfg)
    let bound = sh.trauma * sh.trauma * cfg.maxShakeOffset + 1e-12
    if abs(o.x) > bound || abs(o.y) > bound { ok = false }
    worst = max(worst, abs(o.x)); t += 1.0 / 60
}
check(ok && worst > 0.05, "shake stays within trauma^2 * max and is visible")
check(abs(t - 1 / cfg.traumaDecay) < 0.05 && sh.shakeOffset(cfg).x == 0, "trauma 1 decays to zero in 1/decay seconds")

// 8. shake is a pure function of time (replay safe), render centre stays in bounds
var a = Camera2D(center: Vec2(0, 0)), b = Camera2D(center: Vec2(0, 0))
a.addTrauma(1); b.addTrauma(1)
for _ in 0..<30 { a.update(dt: 1.0 / 60, target: Vec2(0, 0), targetVelocity: still, cfg: cfg); b.update(dt: 1.0 / 60, target: Vec2(0, 0), targetVelocity: still, cfg: cfg) }
let rc = a.renderCenter(cfg)
check(a.shakeOffset(cfg).x == b.shakeOffset(cfg).x && rc.x >= cfg.viewHalf.x && rc.y >= cfg.viewHalf.y, "same inputs give the same shake, and the shaken view is still clamped to the level")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
