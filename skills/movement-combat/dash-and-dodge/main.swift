import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
func near(_ a: Double, _ b: Double, _ e: Double) -> Bool { abs(a - b) < e }

let cfg = DashConfig()
let dt = 1.0 / 240
let right = (x: 1.0, y: 0.0), none = (x: 0.0, y: 0.0)

struct Run { var starts: [Double] = []; var dashTime = 0.0; var invTime = 0.0; var dist = 0.0 }

/// Simulate `seconds`; `presses` are press times; `aim` may depend on time.
func run(seconds: Double, presses: [Double], config: DashConfig = cfg, aim: (Double) -> (x: Double, y: Double) = { _ in right }) -> Run {
    var c = DashController(config), r = Run(), t = 0.0
    var pending = presses.sorted()
    while t < seconds {
        var pressed = false
        while let p = pending.first, p <= t + 1e-9 { pressed = true; pending.removeFirst() }
        let o = c.update(dt: dt, pressed: pressed, aim: aim(t), facing: right, cfg: config)
        if o.started { r.starts.append(t) }
        if let v = o.velocity { r.dashTime += dt; r.dist += (v.x * v.x + v.y * v.y).squareRoot() * dt }
        if o.invulnerable { r.invTime += dt }
        t += dt
    }
    return r
}

// 1. one dash: duration, distance, i-frame length
let one = run(seconds: 1, presses: [0.1])
check(one.starts.count == 1 && near(one.starts[0], 0.1, dt), "a press starts a dash immediately")
check(near(one.dashTime, 0.18, 0.01) && near(one.dist, 14 * 0.18, 0.05), "the dash lasts 0.18 s and covers speed * duration = 2.52 units")
check(near(one.invTime, 0.12, 0.01), "invulnerable for exactly the 0.02 to 0.14 s window (0.12 s)")

// 2. speed curve is front loaded: faster at the start than at the end
var c = DashController(cfg)
let first = c.update(dt: dt, pressed: true, aim: right, facing: right, cfg: cfg).velocity!.x
var last = first
for _ in 0..<40 { if let v = c.update(dt: dt, pressed: false, aim: right, facing: right, cfg: cfg).velocity { last = v.x } }
check(first > 16 && last < 11, "dash speed eases from about 17.5 down to about 10.5")

// 3. direction is locked at the start
let steer = run(seconds: 0.5, presses: [0], aim: { $0 < 0.001 ? (1, 0) : (0, 1) })
var lock = DashController(cfg); var vyMax = 0.0
_ = lock.update(dt: dt, pressed: true, aim: right, facing: right, cfg: cfg)
for _ in 0..<40 { if let v = lock.update(dt: dt, pressed: false, aim: (0, 1), facing: right, cfg: cfg).velocity { vyMax = max(vyMax, abs(v.y)) } }
check(vyMax == 0 && steer.starts.count == 1, "steering during the dash does not change its direction")

// 4. no aim: dash along facing
var f = DashController(cfg)
let fv = f.update(dt: dt, pressed: true, aim: none, facing: (-1, 0), cfg: cfg).velocity!
check(fv.x < 0 && fv.y == 0, "with no aim input the dash follows the facing direction")

// 5. cooldown and buffer: spam presses, dashes are exactly one recharge time apart
let spam = run(seconds: 2, presses: stride(from: 0.0, to: 2.0, by: 0.05).map { $0 })
let gaps = zip(spam.starts, spam.starts.dropFirst()).map { $1 - $0 }
check(spam.starts.count >= 4 && gaps.allSatisfy { near($0, 0.45, 0.03) }, "spamming dashes exactly every 0.45 s (the recharge time)")

// 6. buffer window: a press just inside it fires when ready, a press outside it is lost
let inside = run(seconds: 1, presses: [0, 0.45 - 0.10])
let outside = run(seconds: 1, presses: [0, 0.45 - 0.20])
check(inside.starts.count == 2 && near(inside.starts[1], 0.45, 0.02), "a press 0.10 s before ready is buffered and fires at 0.45 s")
check(outside.starts.count == 1, "a press 0.20 s before ready is forgotten")

// 7. two charges
var two = cfg; two.maxCharges = 2
let burst = run(seconds: 1.5, presses: [0, 0.3, 0.6], config: two)
check(burst.starts.count == 3 && near(burst.starts[1], 0.3, 0.02) && burst.starts[2] > 0.44, "two charges: back to back dashes, the third waits for a recharge")

// 8. not invulnerable outside the dash, HUD progress
var d = DashController(cfg)
let idle = d.update(dt: dt, pressed: false, aim: right, facing: right, cfg: cfg)
check(!idle.invulnerable && idle.velocity == nil && d.chargeProgress(cfg) == 1, "idle: no velocity, no i-frames, charge ready")
_ = d.update(dt: dt, pressed: true, aim: right, facing: right, cfg: cfg)
for _ in 0..<54 { _ = d.update(dt: dt, pressed: false, aim: right, facing: right, cfg: cfg) }     // 0.225 s
check(near(d.chargeProgress(cfg), 0.5, 0.03), "cooldown ring reads about 50% half way through the recharge")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
