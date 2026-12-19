import Foundation

var passedChecks = 0
var failedChecks = 0

func check(_ condition: Bool, _ message: String) {
    if condition {
        passedChecks += 1
        print("[PASS] \(message)")
    } else {
        failedChecks += 1
        print("[FAIL] \(message)")
    }
}

func approx(_ a: Double, _ b: Double, eps: Double = 1e-4) -> Bool {
    abs(a - b) <= eps
}

func dumpDataForPlot() {
    let dz = 0.18
    let outer = 64.0
    var rows: [[String: Double]] = []
    for i in 0...100 {
        let r = Double(i) / 100.0
        let unscaled = r <= dz ? 0.0 : r
        let lin = VirtualJoystick.evaluateCurve(normalizedRadius: r, deadZone: dz, exponent: 1.0)
        let exp15 = VirtualJoystick.evaluateCurve(normalizedRadius: r, deadZone: dz, exponent: 1.5)
        let exp18 = VirtualJoystick.evaluateCurve(normalizedRadius: r, deadZone: dz, exponent: 1.8)
        let exp20 = VirtualJoystick.evaluateCurve(normalizedRadius: r, deadZone: dz, exponent: 2.0)
        rows.append([
            "r": r,
            "unscaled": unscaled,
            "linear": lin,
            "exp15": exp15,
            "exp18": exp18,
            "exp20": exp20
        ])
    }
    let payload: [String: Any] = [
        "outerRadius": outer,
        "deadZoneFraction": dz,
        "responseExponent": 1.8,
        "zone": ["x": 20.0, "y": 20.0, "w": 220.0, "h": 220.0],
        "origin": ["x": 125.0, "y": 120.0],
        "knob": ["x": 168.0, "y": 152.0],
        "curves": rows
    ]
    if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
       let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

if CommandLine.arguments.contains("--dump") {
    dumpDataForPlot()
    exit(0)
}

// 1. Inside radial dead zone outputs exact zero
do {
    let cfg = JoystickConfig(
        mode: .fixed(origin: Vec2(x: 100, y: 100)),
        outerRadius: 64.0,
        deadZoneFraction: 0.18,
        responseExponent: 1.8
    )
    let stick = VirtualJoystick(config: cfg)
    let accepted = stick.touchDown(id: 1, at: Vec2(x: 100, y: 100))
    stick.touchMove(id: 1, to: Vec2(x: 100 + 11.0, y: 100)) // 11 / 64 = 0.171875 < 0.18
    check(accepted && stick.state.output == .zero, "Inside dead zone outputs exact zero")
}

// 2. Just outside dead zone starts smoothly near zero (no discontinuity jump)
do {
    let cfg = JoystickConfig(
        mode: .fixed(origin: Vec2(x: 100, y: 100)),
        outerRadius: 64.0,
        deadZoneFraction: 0.18,
        responseExponent: 1.8
    )
    let stick = VirtualJoystick(config: cfg)
    stick.touchDown(id: 1, at: Vec2(x: 100, y: 100))
    let justOutsideR = (0.18 + 0.01) * 64.0
    stick.touchMove(id: 1, to: Vec2(x: 100 + justOutsideR, y: 100))
    let mag = stick.state.output.length
    let expected = pow(0.01 / 0.82, 1.8)
    check(mag > 0.0 && mag < 0.005 && approx(mag, expected, eps: 1e-5),
          String(format: "Just outside dead zone starts smoothly near zero (mag=%.6f)", mag))
}

// 3. Outer clamp caps output magnitude strictly to 1.0
do {
    let cfg = JoystickConfig(
        mode: .fixed(origin: Vec2(x: 100, y: 100)),
        outerRadius: 64.0,
        deadZoneFraction: 0.18,
        responseExponent: 1.8
    )
    let stick = VirtualJoystick(config: cfg)
    stick.touchDown(id: 1, at: Vec2(x: 100, y: 100))
    stick.touchMove(id: 1, to: Vec2(x: 100 + 240.0, y: 100 + 180.0)) // 300 pt = 4.68x outerRadius
    let mag = stick.state.output.length
    let knobDist = stick.state.knobPosition.distance(to: stick.state.origin)
    check(approx(mag, 1.0, eps: 1e-6) && approx(knobDist, 64.0, eps: 1e-6),
          String(format: "Outer clamp caps output to 1.0 and knob to 64pt (mag=%.6f, knob=%.2f)", mag, knobDist))
}

// 4. Response exponent shapes mid-range precision
do {
    let midNormR = 0.18 + 0.5 * (1.0 - 0.18) // 0.59 -> 50% of active travel
    let linear = VirtualJoystick.evaluateCurve(normalizedRadius: midNormR, deadZone: 0.18, exponent: 1.0)
    let exp18 = VirtualJoystick.evaluateCurve(normalizedRadius: midNormR, deadZone: 0.18, exponent: 1.8)
    let exp20 = VirtualJoystick.evaluateCurve(normalizedRadius: midNormR, deadZone: 0.18, exponent: 2.0)
    check(approx(linear, 0.5, eps: 1e-6) && approx(exp18, pow(0.5, 1.8), eps: 1e-6) && exp20 < exp18 && exp18 < linear,
          String(format: "Response curve shapes mid-range (lin=%.3f, exp1.8=%.3f, exp2.0=%.3f)", linear, exp18, exp20))
}

// 5. Floating origin re-centers on touch-down inside bounds and rejects outside touches
do {
    let zone = Rect2D(x: 0, y: 0, width: 200, height: 200)
    let cfg = JoystickConfig(
        mode: .floating(activationZone: zone, restOrigin: Vec2(x: 80, y: 80), followOverflow: false),
        outerRadius: 64.0,
        deadZoneFraction: 0.18,
        responseExponent: 1.5
    )
    let stick = VirtualJoystick(config: cfg)
    let rejectedOutside = stick.touchDown(id: 1, at: Vec2(x: 260, y: 100))
    let acceptedInside = stick.touchDown(id: 2, at: Vec2(x: 135, y: 92))
    let originAtTouch = stick.state.origin
    let outputAtTouch = stick.state.output
    stick.touchUp(id: 2)
    check(!rejectedOutside && acceptedInside && originAtTouch == Vec2(x: 135, y: 92) &&
          outputAtTouch == .zero && stick.state.origin == Vec2(x: 80, y: 80),
          "Floating origin snaps to touch-down, rejects outside zone, and resets on release")
}

// 6. 8-way and 4-way cardinal snap quantize directions accurately
do {
    let cfg8 = JoystickConfig(
        mode: .fixed(origin: .zero),
        outerRadius: 50.0,
        deadZoneFraction: 0.1,
        responseExponent: 1.0,
        snapMode: .eightWay
    )
    let stick8 = VirtualJoystick(config: cfg8)
    stick8.touchDown(id: 1, at: .zero)
    // 38 degrees -> snaps to 45 degrees (pi/4)
    let angleRad = 38.0 * Double.pi / 180.0
    stick8.touchMove(id: 1, to: Vec2(x: 50.0 * cos(angleRad), y: 50.0 * sin(angleRad)))
    let snappedAngle8 = atan2(stick8.state.output.y, stick8.state.output.x) * 180.0 / Double.pi

    let cfg4 = JoystickConfig(
        mode: .fixed(origin: .zero),
        outerRadius: 50.0,
        deadZoneFraction: 0.1,
        responseExponent: 1.0,
        snapMode: .fourWay
    )
    let stick4 = VirtualJoystick(config: cfg4)
    stick4.touchDown(id: 2, at: .zero)
    stick4.touchMove(id: 2, to: Vec2(x: 50.0 * cos(angleRad), y: 50.0 * sin(angleRad)))
    let snappedAngle4 = atan2(stick4.state.output.y, stick4.state.output.x) * 180.0 / Double.pi

    check(approx(snappedAngle8, 45.0, eps: 1e-4) && approx(snappedAngle4, 0.0, eps: 1e-4),
          String(format: "Cardinal snap quantizes 38 deg -> %.1f (8-way) and %.1f (4-way)", snappedAngle8, snappedAngle4))
}

// 7. Tap below slop and duration triggers tap
do {
    let rec = TouchGestureRecogniser()
    rec.touchDown(id: 1, at: Vec2(x: 50, y: 50))
    _ = rec.step(dt: 0.08)
    rec.touchMove(id: 1, to: Vec2(x: 56, y: 54)) // dist ~7.2 pt < 14 pt slop
    let ev = rec.touchUp(id: 1)
    check(ev == [.tap(at: Vec2(x: 56, y: 54))], "Short touch within slop triggers tap")
}

// 8. Holding past long-press threshold fires longPress once and cancels tap
do {
    let rec = TouchGestureRecogniser()
    rec.touchDown(id: 1, at: Vec2(x: 100, y: 100))
    let before = rec.step(dt: 0.30)
    let atHold = rec.step(dt: 0.20) // total 0.50 s >= 0.45 s
    let afterHold = rec.step(dt: 0.20)
    let onRelease = rec.touchUp(id: 1)
    check(before.isEmpty && atHold == [.longPress(at: Vec2(x: 100, y: 100))] &&
          afterHold.isEmpty && onRelease.isEmpty,
          "Hold triggers longPress once and cancels tap on release")
}

// 9. Fast drag triggers 8-way swipe with exact direction; slow drag does not
do {
    let rec = TouchGestureRecogniser(config: GestureConfig(swipeGranularity: .eightWay))
    rec.touchDown(id: 1, at: Vec2(x: 10, y: 10))
    _ = rec.step(dt: 0.12)
    rec.touchMove(id: 1, to: Vec2(x: 60, y: 60)) // dx=50, dy=50 -> dist=70.71, v=589 pt/s, upRight
    let fastEvents = rec.touchUp(id: 1)

    rec.touchDown(id: 2, at: Vec2(x: 10, y: 10))
    _ = rec.step(dt: 0.60)
    rec.touchMove(id: 2, to: Vec2(x: 60, y: 10)) // dist=50, v=83.3 pt/s < 220 pt/s
    let slowEvents = rec.touchUp(id: 2)

    var swipeOK = false
    if case .swipe(let dir, let vel, _, _) = fastEvents.first {
        swipeOK = (dir == .upRight && vel > 580.0)
    }
    check(swipeOK && slowEvents.isEmpty, "Fast diagonal drag emits upRight swipe; slow drag emits nothing")
}

// 10. 4-way swipe classifies diagonal cleanly into cardinal axis
do {
    let rec = TouchGestureRecogniser(config: GestureConfig(swipeGranularity: .fourWay))
    rec.touchDown(id: 1, at: Vec2(x: 100, y: 100))
    _ = rec.step(dt: 0.10)
    rec.touchMove(id: 1, to: Vec2(x: 80, y: 170)) // dx=-20, dy=+70 -> up
    let ev = rec.touchUp(id: 1)
    var isUp = false
    if case .swipe(let dir, _, _, _) = ev.first { isUp = (dir == .up) }
    check(isUp, "4-way swipe classifies steep upward drag as .up")
}

// 11. Double-tap window fires doubleTap vs expired second tap fires tap
do {
    let rec = TouchGestureRecogniser()
    // First tap at t=0.05
    rec.touchDown(id: 1, at: Vec2(x: 40, y: 40))
    _ = rec.step(dt: 0.05)
    let e1 = rec.touchUp(id: 1)

    // Second tap 0.18 s later (within 0.30 s window)
    _ = rec.step(dt: 0.13)
    rec.touchDown(id: 2, at: Vec2(x: 44, y: 42))
    _ = rec.step(dt: 0.05)
    let e2 = rec.touchUp(id: 2)

    // Third tap after 0.50 s gap, then fourth tap after 0.45 s gap (expired window)
    _ = rec.step(dt: 0.50)
    rec.touchDown(id: 3, at: Vec2(x: 40, y: 40))
    _ = rec.step(dt: 0.05)
    let e3 = rec.touchUp(id: 3)

    _ = rec.step(dt: 0.40)
    rec.touchDown(id: 4, at: Vec2(x: 40, y: 40))
    _ = rec.step(dt: 0.05)
    let e4 = rec.touchUp(id: 4)

    check(e1 == [.tap(at: Vec2(x: 40, y: 40))] &&
          e2 == [.doubleTap(at: Vec2(x: 44, y: 42))] &&
          e3 == [.tap(at: Vec2(x: 40, y: 40))] &&
          e4 == [.tap(at: Vec2(x: 40, y: 40))],
          "Double-tap fires inside 0.30 s window and resets to normal tap after expiry")
}

// 12. Determinism and throughput benchmark
do {
    func runScript() -> ([Vec2], [GestureEvent]) {
        let stick = VirtualJoystick(config: JoystickConfig(
            mode: .floating(
                activationZone: Rect2D(x: 0, y: 0, width: 300, height: 300),
                restOrigin: Vec2(x: 80, y: 80),
                followOverflow: true
            ),
            outerRadius: 64.0,
            deadZoneFraction: 0.18,
            responseExponent: 1.8
        ))
        let rec = TouchGestureRecogniser()
        var outs: [Vec2] = []
        var evs: [GestureEvent] = []

        stick.touchDown(id: 1, at: Vec2(x: 100, y: 100))
        for i in 0..<20 {
            let angle = Double(i) * 0.3
            let radius = Double(i) * 5.0
            stick.touchMove(id: 1, to: Vec2(x: 100 + cos(angle) * radius, y: 100 + sin(angle) * radius))
            outs.append(stick.state.output)
        }
        stick.touchUp(id: 1)

        rec.touchDown(id: 10, at: Vec2(x: 20, y: 20))
        evs.append(contentsOf: rec.step(dt: 0.06))
        evs.append(contentsOf: rec.touchUp(id: 10))
        rec.touchDown(id: 11, at: Vec2(x: 20, y: 20))
        evs.append(contentsOf: rec.step(dt: 0.50))
        evs.append(contentsOf: rec.touchUp(id: 11))
        return (outs, evs)
    }

    let r1 = runScript()
    let r2 = runScript()

    let stickBench = VirtualJoystick(config: JoystickConfig(
        mode: .fixed(origin: .zero),
        outerRadius: 64.0,
        deadZoneFraction: 0.18,
        responseExponent: 1.8
    ))
    stickBench.touchDown(id: 1, at: .zero)
    let iters = 200_000
    let t0 = Date().timeIntervalSinceReferenceDate
    var sink = 0.0
    for i in 0..<iters {
        let x = Double(i & 127) - 64.0
        let y = Double((i >> 3) & 127) - 64.0
        stickBench.touchMove(id: 1, to: Vec2(x: x, y: y))
        sink += stickBench.state.output.x
    }
    let elapsed = max(1e-6, Date().timeIntervalSinceReferenceDate - t0)
    let opsPerSec = Double(iters) / elapsed
    print(String(format: "[BENCH] joystick updates: %.2fM ops/s (%.3f ms for %d updates, sink=%.2f)",
                 opsPerSec / 1e6, elapsed * 1000.0, iters, sink))

    check(r1.0 == r2.0 && r1.1 == r2.1 && opsPerSec > 100_000,
          "Deterministic joystick + gesture replay matches bit-for-bit")
}

print("Summary: \(passedChecks) passed, \(failedChecks) failed")
if failedChecks > 0 {
    exit(1)
}
print("all checks PASS")
