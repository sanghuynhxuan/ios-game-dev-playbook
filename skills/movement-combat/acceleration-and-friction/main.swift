import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

let p = MoveParams()

/// Simulate `seconds` of constant input, returns (velocity, position).
func sim(v0: Double = 0, x0: Double = 0, input: Double, grounded: Bool = true, grip: Double = 1,
         seconds: Double, dt: Double) -> (v: Double, x: Double) {
    var v = v0, x = x0
    let n = Int((seconds / dt).rounded())
    for _ in 0..<n {
        v = stepVelocity(v, input: input, grounded: grounded, grip: grip, params: p, dt: dt)
        x += v * dt
    }
    return (v, x)
}

// 1. reaches max speed in maxSpeed/accel seconds
let tMax = timeToMax(p)
check(sim(input: 1, seconds: tMax - 0.02, dt: 1.0 / 240).v < p.maxSpeed - 0.5, "just before tMax the speed is below max")
check(abs(sim(input: 1, seconds: tMax + 0.02, dt: 1.0 / 240).v - p.maxSpeed) < 1e-9, "at tMax the speed equals max")

// 2. never exceeds max from input alone
var vmax = 0.0, v = 0.0
for _ in 0..<600 { v = stepVelocity(v, input: 1, grounded: true, params: p, dt: 1.0 / 60); vmax = max(vmax, abs(v)) }
check(vmax <= p.maxSpeed + 1e-12, "input alone never exceeds maxSpeed")

// 3. frame-rate independence of velocity
let a = sim(input: 1, seconds: 0.1, dt: 1.0 / 60).v
let b = sim(input: 1, seconds: 0.1, dt: 1.0 / 240).v
check(abs(a - b) < 1e-9, "velocity after 0.1s identical at 60 and 240 Hz")

// 4. ice takes much longer to stop than grip
func stopTime(grip: Double) -> Double {
    var v = p.maxSpeed, t = 0.0
    while v > 0 && t < 10 { v = stepVelocity(v, input: 0, grounded: true, grip: grip, params: p, dt: 1.0 / 240); t += 1.0 / 240 }
    return t
}
check(abs(stopTime(grip: 1) - 0.12) < 0.01, "grip stop time is about 6/50 = 0.12 s")
check(abs(stopTime(grip: 0.1) - 1.2) < 0.02, "ice (grip 0.1) stop time is about 1.2 s")

// 5. stopping distance formula matches simulation
let sd = sim(v0: p.maxSpeed, input: 0, grip: 0.1, seconds: 3, dt: 1.0 / 1000).x
check(abs(sd - stoppingDistance(speed: p.maxSpeed, p, grip: 0.1)) < 0.02, "stoppingDistance formula matches simulation on ice")

// 6. turning around is faster than normal accel
let turn = stepVelocity(4, input: -1, grounded: true, params: p, dt: 0.01)
let plain = stepVelocity(4, input: 1, grounded: true, params: p, dt: 0.01) - 4
check(abs(turn - 4) > abs(plain), "reversing changes velocity faster than accelerating")

// 7. air control is weaker than ground control
let g = stepVelocity(0, input: 1, grounded: true, params: p, dt: 0.05)
let air = stepVelocity(0, input: 1, grounded: false, params: p, dt: 0.05)
check(air < g && air > 0, "air accel is positive but weaker than ground accel")

// 8. momentum kept in the air with no input
let airDrift = stepVelocity(6, input: 0, grounded: false, params: p, dt: 0.1)
let groundDrift = stepVelocity(6, input: 0, grounded: true, params: p, dt: 0.1)
check(airDrift > groundDrift + 3, "airborne speed barely drops with no input")

// 9. overspeed (knockback) is not clamped instantly and input cannot add to it
let o1 = stepVelocity(12, input: 1, grounded: true, params: p, dt: 1.0 / 60)
check(o1 < 12 && o1 > 11.5, "overspeed bleeds slowly (12 -> about 11.87)")
check(o1 <= 12, "holding forward never adds to overspeed")

// 10. analog half stick targets half speed
let half = sim(input: 0.5, seconds: 2, dt: 1.0 / 60).v
check(abs(half - 3) < 1e-9, "input 0.5 settles at half max speed")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
