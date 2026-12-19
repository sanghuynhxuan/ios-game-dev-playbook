import Foundation

/// Y-up world. Designers specify height and time to apex; gravity and jump speed are derived.
struct JumpConfig {
    var height = 2.5               // apex height of a full (held) jump, world units
    var timeToApex = 0.4           // seconds from takeoff to apex of a full jump
    var releaseGravityMult = 2.8   // extra gravity while rising with the button released (variable height)
    var fallGravityMult = 1.5      // heavier on the way down
    var fastFallMult = 2.0         // extra on top of fall mult while holding down
    var terminalSpeed = 20.0       // max downward speed
    var coyoteTime = 0.1           // grace after leaving the ground
    var bufferTime = 0.1           // grace before landing

    var gravity: Double { 2 * height / (timeToApex * timeToApex) }   // g = 2h / t^2
    var jumpSpeed: Double { 2 * height / timeToApex }                // v0 = 2h / t = g * t
}

struct JumpState {
    var vy = 0.0
    var coyote = 0.0
    var buffer = 0.0

    /// Advance one frame. `grounded` is the caller's ground test at the start of the frame.
    /// Returns the vertical displacement to apply this frame and whether a jump started.
    mutating func step(dt: Double, grounded: Bool, pressed: Bool, held: Bool, down: Bool = false,
                       cfg: JumpConfig) -> (dy: Double, jumped: Bool) {
        coyote = grounded ? cfg.coyoteTime : max(0, coyote - dt)
        buffer = pressed ? cfg.bufferTime : max(0, buffer - dt)

        var jumped = false
        if buffer > 0 && coyote > 0 {
            vy = cfg.jumpSpeed
            buffer = 0
            coyote = 0            // spend it: no second jump from the same grace window
            jumped = true
        }
        if grounded && !jumped {
            vy = 0
            return (0, false)
        }

        var mult = 1.0
        if vy > 0 { if !held { mult = cfg.releaseGravityMult } }
        else { mult = cfg.fallGravityMult * (down ? cfg.fastFallMult : 1) }

        let g = cfg.gravity * mult
        let dy = vy * dt - 0.5 * g * dt * dt        // exact for constant acceleration over the frame
        vy = max(vy - g * dt, -cfg.terminalSpeed * (down ? 1.5 : 1))
        return (dy, jumped)
    }
}
