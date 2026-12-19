import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

let cfg = JumpConfig()
let dt = 1.0 / 60

/// Flat floor at y = 0. `holdFrames`: how many frames the button stays down after the press frame.
/// Returns (apex height, time of apex, airtime).
func flatJump(holdFrames: Int, down: Bool = false) -> (apex: Double, tApex: Double, air: Double, vmin: Double) {
    var s = JumpState(); var y = 0.0
    var apex = 0.0, tApex = 0.0, t = 0.0, vmin = 0.0, started = false
    for f in 0..<600 {
        let grounded = y <= 0 && s.vy <= 0
        let pressed = f == 0
        let held = f <= holdFrames
        let r = s.step(dt: dt, grounded: grounded, pressed: pressed, held: held, down: down && s.vy < 0, cfg: cfg)
        y += r.dy
        if r.jumped { started = true }
        if y < 0 { y = 0 }
        if started { t += dt }
        vmin = min(vmin, s.vy)
        if y > apex { apex = y; tApex = t }
        if started && y == 0 && f > 3 { break }
    }
    return (apex, tApex, t, vmin)
}

// 1. derived constants
check(abs(cfg.gravity - 31.25) < 1e-9 && abs(cfg.jumpSpeed - 12.5) < 1e-9, "g = 2h/t^2 = 31.25 and v0 = 2h/t = 12.5 for h=2.5, t=0.4")

// 2. full jump apex and time
let full = flatJump(holdFrames: 100)
check(abs(full.apex - 2.5) < 0.05, "held jump reaches the designed height (within 2%)")
check(abs(full.tApex - 0.4) < 0.03, "held jump reaches apex at about 0.4 s")

// 3. variable height
let tap = flatJump(holdFrames: 0)
let mid = flatJump(holdFrames: 8)
check(tap.apex < 0.5 * full.apex, "a tap jumps less than half height")
check(tap.apex < mid.apex && mid.apex < full.apex, "height grows monotonically with hold time")
check(tap.apex > 0.3, "even a tap clears 0.3 units (never a zero-height jump)")

// 4. falling is faster than rising, fast fall is faster still
check(full.air < 2 * full.tApex, "airtime shorter than a symmetric arc (heavier fall)")
let ff = flatJump(holdFrames: 100, down: true)
check(ff.air < full.air, "holding down shortens the fall")
check(ff.vmin >= -cfg.terminalSpeed * 1.5 - 1e-9 && full.vmin >= -cfg.terminalSpeed - 1e-9, "fall speed is capped (normal and fast fall)")

// 5. coyote time: walked off a ledge, `frames` later the player presses jump
func coyoteJump(framesAfterLedge: Int) -> Bool {
    var s = JumpState()
    // standing on ground for a while
    for _ in 0..<5 { _ = s.step(dt: dt, grounded: true, pressed: false, held: false, cfg: cfg) }
    for f in 0..<framesAfterLedge + 1 {
        let r = s.step(dt: dt, grounded: false, pressed: f == framesAfterLedge, held: true, cfg: cfg)
        if r.jumped { return true }
    }
    return false
}
check(coyoteJump(framesAfterLedge: 4), "jump 4 frames (0.067 s) after the ledge works")
check(!coyoteJump(framesAfterLedge: 9), "jump 9 frames (0.15 s) after the ledge is refused")

// 6. buffer: press `framesBefore` frames before touching the floor
func bufferedJump(framesBefore: Int) -> Bool {
    var s = JumpState()
    for f in 0..<framesBefore {
        _ = s.step(dt: dt, grounded: false, pressed: f == 0, held: true, cfg: cfg)
    }
    return s.step(dt: dt, grounded: true, pressed: false, held: true, cfg: cfg).jumped
}
check(bufferedJump(framesBefore: 4), "press 4 frames before landing jumps on touchdown")
check(!bufferedJump(framesBefore: 9), "press 9 frames before landing is forgotten")

// 7. coyote is spent by the jump: no double jump
var s2 = JumpState()
_ = s2.step(dt: dt, grounded: true, pressed: false, held: false, cfg: cfg)
let j1 = s2.step(dt: dt, grounded: false, pressed: true, held: true, cfg: cfg)
let j2 = s2.step(dt: dt, grounded: false, pressed: true, held: true, cfg: cfg)
check(j1.jumped && !j2.jumped, "coyote jump cannot be repeated in the air")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
