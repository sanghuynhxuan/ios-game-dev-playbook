import Foundation

/// Horizontal movement tuning. All speeds are world units per second.
struct MoveParams {
    var maxSpeed = 6.0          // top speed from input
    var accel = 40.0            // speeding up in the held direction
    var decel = 50.0            // slowing down with no input
    var turnAccel = 90.0        // input opposite to current velocity
    var airAccelScale = 0.6     // multiplier on accel/turnAccel while airborne
    var airDecelScale = 0.15    // multiplier on decel while airborne (momentum is kept)
    var overspeedDecel = 8.0    // bleed rate when faster than maxSpeed (knockback, dash)
}

/// Move `v` toward `target` by at most `maxDelta`. Never overshoots.
func moveToward(_ v: Double, _ target: Double, _ maxDelta: Double) -> Double {
    if abs(target - v) <= maxDelta { return target }
    return v + (target > v ? maxDelta : -maxDelta)
}

/// One velocity update. `input` is -1...1, `grip` scales ground rates (1 = normal floor, 0.1 = ice).
func stepVelocity(_ v: Double, input: Double, grounded: Bool, grip: Double = 1,
                  params p: MoveParams, dt: Double) -> Double {
    let inp = max(-1, min(1, input))
    let ground = grounded ? grip : 1

    // Faster than max and still pushing the same way: never add speed, only bleed it slowly.
    if inp != 0, abs(v) > p.maxSpeed, (v < 0) == (inp < 0) {
        let target = (inp < 0 ? -1.0 : 1.0) * p.maxSpeed
        return moveToward(v, target, p.overspeedDecel * ground * dt)
    }

    let target = inp * p.maxSpeed
    let rate: Double
    if inp == 0 {
        rate = p.decel * (grounded ? grip : p.airDecelScale)
    } else if v != 0, (v < 0) != (inp < 0) {
        rate = p.turnAccel * (grounded ? grip : p.airAccelScale)
    } else if abs(target) < abs(v) {
        rate = p.decel * (grounded ? grip : p.airDecelScale)   // analog stick eased off
    } else {
        rate = p.accel * (grounded ? grip : p.airAccelScale)
    }
    return moveToward(v, target, rate * dt)
}

/// Seconds to reach max speed from rest on a surface with the given grip.
func timeToMax(_ p: MoveParams, grip: Double = 1) -> Double { p.maxSpeed / (p.accel * grip) }

/// Distance covered while braking from speed `v` to 0 with constant deceleration.
func stoppingDistance(speed v: Double, _ p: MoveParams, grip: Double = 1) -> Double {
    let d = p.decel * grip
    return v * v / (2 * d)
}
