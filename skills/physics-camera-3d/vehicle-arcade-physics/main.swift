import Foundation
import simd

var passCount = 0
var failCount = 0

func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    if condition() {
        passCount += 1
        print("[PASS] \(label)")
    } else {
        failCount += 1
        print("[FAIL] \(label)")
    }
}

func runHairpinScenario(useDrift: Bool, config: VehicleConfig, dt: Float = 1.0 / 60.0) -> [[String: Any]] {
    var state = VehicleState(position: SIMD2<Float>(0, 0), velocity: SIMD2<Float>(24.0, 0), heading: 0)
    var frames: [[String: Any]] = []
    let totalTime: Float = 3.8
    let steps = Int(round(totalTime / dt))

    for i in 0...steps {
        let t = Float(i) * dt
        var steer: Float = 0.0
        var drift = false
        if t >= 0.40 && t < 1.50 {
            steer = 1.0
            drift = useDrift
        } else if t >= 1.50 && t < 1.75 {
            steer = useDrift ? -0.15 : 0.25
            drift = false
        }
        let input = VehicleInput(throttle: 1.0, brake: 0.0, steer: steer, driftHeld: drift)
        if i % 2 == 0 {
            frames.append([
                "t": t,
                "x": state.position.x,
                "z": state.position.y,
                "heading": state.heading,
                "speed": state.speed,
                "slipDeg": state.slipAngleRad * 180.0 / Float.pi,
                "isDrifting": state.isDrifting,
                "boostActive": state.boostTimer > 0,
                "driftMeter": state.driftMeter,
            ])
        }
        state = ArcadeVehicleSim.step(state: state, input: input, config: config, dt: dt)
    }
    return frames
}

func dumpVisualData() {
    let cfg = VehicleConfig()
    let gripFrames = runHairpinScenario(useDrift: false, config: cfg)
    let driftFrames = runHairpinScenario(useDrift: true, config: cfg)

    let payload: [String: Any] = [
        "baseTopSpeed": cfg.baseTopSpeed,
        "boostTopSpeed": cfg.boostTopSpeed,
        "slipThresholdDeg": cfg.slipThresholdRad * 180.0 / Float.pi,
        "grip": gripFrames,
        "drift": driftFrames,
    ]
    if let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
       let text = String(data: data, encoding: .utf8) {
        print(text)
    }
}

if CommandLine.arguments.contains("--dump") {
    dumpVisualData()
    exit(0)
}

// --- Test Suite ---
let cfg = VehicleConfig()
let dt: Float = 1.0 / 60.0

// 1. Acceleration reaches near baseTopSpeed smoothly without overshoot
var accelState = VehicleState()
var maxSeenSpeed: Float = 0
var monotonic = true
var prevSpd: Float = 0
for _ in 0..<360 { // 6.0 s
    accelState = ArcadeVehicleSim.step(state: accelState, input: VehicleInput(throttle: 1.0), config: cfg, dt: dt)
    if accelState.speed < prevSpd - 1e-4 { monotonic = false }
    prevSpd = accelState.speed
    maxSeenSpeed = max(maxSeenSpeed, accelState.speed)
}
check(monotonic && accelState.speed > cfg.baseTopSpeed * 0.96 && maxSeenSpeed <= cfg.baseTopSpeed + 0.01,
      String(format: "acceleration reaches top speed smoothly (%.2f / %.1f m/s, monotonic=%@)",
             accelState.speed, cfg.baseTopSpeed, monotonic ? "yes" : "no"))

// 2. Braking stops vehicle cleanly without reversing immediately
var brakeState = VehicleState(position: .zero, velocity: SIMD2<Float>(22.0, 0), heading: 0)
var minFwdDuringBrake: Float = 999
for _ in 0..<120 { // 2.0 s full brake (allowReverse=false)
    brakeState = ArcadeVehicleSim.step(state: brakeState, input: VehicleInput(brake: 1.0, allowReverse: false), config: cfg, dt: dt)
    minFwdDuringBrake = min(minFwdDuringBrake, brakeState.forwardSpeed)
}
check(brakeState.speed < 1e-3 && minFwdDuringBrake >= 0.0,
      String(format: "braking brings 22 m/s car to full stop without reversing (final=%.4f m/s)", brakeState.speed))

// 3. Speed-sensitive steering widens turn radius at high speed vs low speed
func measureTurnRadius(initialSpeed: Float) -> Float {
    var s = VehicleState(position: .zero, velocity: SIMD2<Float>(initialSpeed, 0), heading: 0)
    // Warm up steady cornering for 0.4 s
    let inp = VehicleInput(throttle: 0.0, brake: 0.0, steer: 1.0)
    for _ in 0..<24 {
        s = ArcadeVehicleSim.step(state: s, input: inp, config: cfg, dt: dt)
        // Hold speed constant to isolate steering curve
        let spd = max(s.speed, 1e-4)
        s.velocity = (s.velocity / spd) * initialSpeed
    }
    return initialSpeed / max(abs(s.yawRate), 1e-4)
}
let lowSpeedRadius = measureTurnRadius(initialSpeed: 8.0)
let highSpeedRadius = measureTurnRadius(initialSpeed: 26.0)
check(highSpeedRadius > lowSpeedRadius * 3.5,
      String(format: "turn radius widens with speed (8 m/s -> R=%.2f m, 26 m/s -> R=%.2f m)",
             lowSpeedRadius, highSpeedRadius))

// 4. High lateral grip keeps slip angle small in normal full-lock turn
var gripState = VehicleState(position: .zero, velocity: SIMD2<Float>(24.0, 0), heading: 0)
var maxGripSlipDeg: Float = 0
for _ in 0..<120 {
    gripState = ArcadeVehicleSim.step(state: gripState, input: VehicleInput(throttle: 1.0, steer: 1.0, driftHeld: false), config: cfg, dt: dt)
    maxGripSlipDeg = max(maxGripSlipDeg, abs(gripState.slipAngleRad) * 180.0 / Float.pi)
}
check(maxGripSlipDeg < 8.5,
      String(format: "normal grip turn limits slip angle cleanly (maxSlip=%.2f deg)", maxGripSlipDeg))

// 5. Drift mode produces sustained slip angle and wider drift arc
var driftState = VehicleState(position: .zero, velocity: SIMD2<Float>(24.0, 0), heading: 0)
var peakDriftSlipDeg: Float = 0
var sustainedHighSlipFrames = 0
for _ in 0..<120 {
    driftState = ArcadeVehicleSim.step(state: driftState, input: VehicleInput(throttle: 1.0, steer: 1.0, driftHeld: true), config: cfg, dt: dt)
    let slipDeg = abs(driftState.slipAngleRad) * 180.0 / Float.pi
    peakDriftSlipDeg = max(peakDriftSlipDeg, slipDeg)
    if slipDeg > 15.0 { sustainedHighSlipFrames += 1 }
}
check(peakDriftSlipDeg > 20.0 && sustainedHighSlipFrames >= 60,
      String(format: "drift mode produces sustained slip (peak=%.2f deg, >15 deg for %d/120 frames)",
             peakDriftSlipDeg, sustainedHighSlipFrames))

// 6. Drift meter stays zero when holding drift below slip threshold (straight line)
var straightDrift = VehicleState(position: .zero, velocity: SIMD2<Float>(24.0, 0), heading: 0)
for _ in 0..<90 {
    straightDrift = ArcadeVehicleSim.step(state: straightDrift, input: VehicleInput(throttle: 1.0, steer: 0.0, driftHeld: true), config: cfg, dt: dt)
}
check(straightDrift.driftMeter == 0.0 && !straightDrift.isDrifting,
      "holding drift while driving straight (below slip threshold) does not charge boost meter")

// 7. Drift charges boost meter cleanly above slip threshold
check(driftState.driftMeter > 0.70,
      String(format: "sustained drift above threshold charges boost meter (meter=%.2f)", driftState.driftMeter))

// 8. Releasing charged drift triggers timed speed boost above baseTopSpeed
var postBoost = driftState
var peakBoostSpeed: Float = 0
for _ in 0..<90 { // 1.5 s straight throttle after releasing drift
    postBoost = ArcadeVehicleSim.step(state: postBoost, input: VehicleInput(throttle: 1.0, steer: 0.0, driftHeld: false), config: cfg, dt: dt)
    peakBoostSpeed = max(peakBoostSpeed, postBoost.speed)
}
check(peakBoostSpeed > cfg.baseTopSpeed + 4.0 && peakBoostSpeed <= cfg.boostTopSpeed + 0.05,
      String(format: "drift release fires speed boost above base top speed (peak=%.2f m/s > %.1f m/s)",
             peakBoostSpeed, cfg.baseTopSpeed))

// 9. Traction assist stabilizes injected lateral oversteer faster than disabled assist
func oversteerRecoveryTime(assistStrength: Float) -> Float {
    var c = cfg
    c.tractionAssistStrength = assistStrength
    var s = VehicleState(position: .zero, velocity: SIMD2<Float>(20.0, 10.0), heading: 0)
    s.yawRate = 2.0
    for step in 1...180 {
        s = ArcadeVehicleSim.step(state: s, input: VehicleInput(throttle: 1.0, steer: 0.0), config: c, dt: dt)
        if abs(s.slipAngleRad) < 0.04 {
            return Float(step) * dt
        }
    }
    return 3.0
}
let tAssistOn = oversteerRecoveryTime(assistStrength: cfg.tractionAssistStrength)
let tAssistOff = oversteerRecoveryTime(assistStrength: 0.0)
check(tAssistOn < tAssistOff * 0.85,
      String(format: "traction assist settles oversteer faster (on=%.3f s vs off=%.3f s)", tAssistOn, tAssistOff))

// 10. Stationary steering produces zero yaw rotation
var staticCar = VehicleState()
for _ in 0..<60 {
    staticCar = ArcadeVehicleSim.step(state: staticCar, input: VehicleInput(steer: 1.0), config: cfg, dt: dt)
}
check(abs(staticCar.heading) < 1e-6 && staticCar.speed < 1e-6,
      "stationary car does not spin in place when steering")

// 11. Frame-rate stability: 60 Hz vs 120 Hz drift+boost trajectory agrees closely
func simulateFixed(hz: Int) -> VehicleState {
    let stepDt = 1.0 / Float(hz)
    let totalSteps = hz * 3
    var s = VehicleState(position: .zero, velocity: SIMD2<Float>(24.0, 0), heading: 0)
    for i in 0..<totalSteps {
        let t = Float(i) * stepDt
        let drift = (t >= 0.3 && t < 1.7)
        let steer: Float = drift ? 1.0 : 0.0
        s = ArcadeVehicleSim.step(state: s, input: VehicleInput(throttle: 1.0, steer: steer, driftHeld: drift), config: cfg, dt: stepDt)
    }
    return s
}
let s60 = simulateFixed(hz: 60)
let s120 = simulateFixed(hz: 120)
let posDiff = simd_length(s60.position - s120.position)
let spdDiff = abs(s60.speed - s120.speed)
check(posDiff < 0.9 && spdDiff < 0.35,
      String(format: "frame-rate stability 60 Hz vs 120 Hz over 3 s drift+boost (posDiff=%.3f m, spdDiff=%.3f m/s)",
             posDiff, spdDiff))

// 12. Throughput benchmark + determinism
let t0 = CFAbsoluteTimeGetCurrent()
var benchState = VehicleState(position: .zero, velocity: SIMD2<Float>(22.0, 0), heading: 0)
let benchSteps = 200_000
for i in 0..<benchSteps {
    let drift = (i % 180) < 90
    benchState = ArcadeVehicleSim.step(
        state: benchState,
        input: VehicleInput(throttle: 1.0, steer: drift ? 0.8 : -0.2, driftHeld: drift),
        config: cfg,
        dt: dt
    )
}
let benchElapsed = CFAbsoluteTimeGetCurrent() - t0
let nsPerStep = (benchElapsed / Double(benchSteps)) * 1e9
let runA = simulateFixed(hz: 60)
let runB = simulateFixed(hz: 60)
let detOK = runA.position.x.bitPattern == runB.position.x.bitPattern &&
            runA.position.y.bitPattern == runB.position.y.bitPattern &&
            runA.heading.bitPattern == runB.heading.bitPattern
check(detOK && !benchState.position.x.isNaN,
      String(format: "determinism & perf: bit-identical replay (%.1f ns/step over 200k steps)", nsPerStep))

if failCount > 0 {
    print("FAILED \(failCount) checks")
    exit(1)
}
print("all checks PASS (\(passCount)/\(passCount))")
