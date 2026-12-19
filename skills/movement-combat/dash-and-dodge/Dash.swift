import Foundation

struct DashConfig {
    var duration = 0.18          // seconds of dash movement
    var speed = 14.0             // average speed: distance = speed * duration = 2.52 units
    var rechargeTime = 0.45      // seconds to regain one charge, counted from the start of the dash
    var iframeStart = 0.02       // invulnerable window inside the dash
    var iframeEnd = 0.14
    var bufferTime = 0.12        // a press this long before the dash is ready is remembered
    var maxCharges = 1
    /// Front-loaded speed shape: 1.25x at the start, 0.75x at the end. The average is exactly 1.0.
    func speedFactor(_ progress: Double) -> Double { 1.25 - 0.5 * progress }
}

struct DashOutput {
    var velocity: (x: Double, y: Double)?   // non-nil while dashing: it replaces normal movement
    var invulnerable: Bool
    var started: Bool
}

struct DashController {
    private(set) var charges: Int
    private(set) var elapsed = -1.0            // < 0: not dashing
    private(set) var rechargeLeft = 0.0
    private(set) var buffer = 0.0
    private var dir = (x: 1.0, y: 0.0)

    init(_ cfg: DashConfig) { charges = cfg.maxCharges }

    var isDashing: Bool { elapsed >= 0 }
    /// 0...1 progress of the next charge, handy for a cooldown ring in the HUD.
    func chargeProgress(_ cfg: DashConfig) -> Double { charges >= cfg.maxCharges ? 1 : 1 - rechargeLeft / cfg.rechargeTime }

    mutating func update(dt: Double, pressed: Bool, aim: (x: Double, y: Double), facing: (x: Double, y: Double),
                         cfg: DashConfig) -> DashOutput {
        // recharge runs all the time
        if charges < cfg.maxCharges {
            rechargeLeft -= dt
            if rechargeLeft <= 0 { charges += 1; rechargeLeft = charges < cfg.maxCharges ? cfg.rechargeTime : 0 }
        }
        buffer = pressed ? cfg.bufferTime : max(0, buffer - dt)

        var started = false
        if !isDashing, buffer > 0, charges > 0 {
            if charges == cfg.maxCharges { rechargeLeft = cfg.rechargeTime }     // first spent charge starts the timer
            charges -= 1
            buffer = 0
            elapsed = 0
            started = true
            let l = (aim.x * aim.x + aim.y * aim.y).squareRoot()
            let f = (facing.x * facing.x + facing.y * facing.y).squareRoot()
            if l > 0.01 { dir = (aim.x / l, aim.y / l) } else if f > 0 { dir = (facing.x / f, facing.y / f) }   // direction is locked here
        }

        guard isDashing else { return DashOutput(velocity: nil, invulnerable: false, started: false) }
        let t = elapsed
        let mid = min(1, (t + dt / 2) / cfg.duration)           // evaluate the speed curve mid-frame for accuracy
        let sp = cfg.speed * cfg.speedFactor(mid)
        let inv = t >= cfg.iframeStart && t < cfg.iframeEnd
        elapsed += dt
        if elapsed >= cfg.duration { elapsed = -1 }
        return DashOutput(velocity: (dir.x * sp, dir.y * sp), invulnerable: inv, started: started)
    }
}
