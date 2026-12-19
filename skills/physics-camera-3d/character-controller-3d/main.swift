import Foundation
import simd

var passed = 0
var failed = 0

func check(_ condition: Bool, _ label: String) {
    if condition {
        passed += 1
        print("PASS: \(label)")
    } else {
        failed += 1
        print("FAIL: \(label)")
    }
}

/// Build the side-view 3D obstacle course used for both tests and visualization:
/// Flat [0..3] -> 30-deg ramp [3..6.464, y: 0..2] -> Landing [6.464..8.5, y: 2] ->
/// 3 stairs of 0.25 m each [8.5..10.6, y: 2.25, 2.50, 2.75] -> Top deck [10.6..12.5, y: 2.75] ->
/// Crest into 25-deg downhill ramp [12.5..16.125, y: 2.75..1.06] -> Flat [16.125..19.0, y: 1.06] ->
/// Steep 60-deg wall starting at x = 18.6.
func buildCourse() -> (world: [Collider3D], profile: [[Float]]) {
    var world: [Collider3D] = []
    let w: Float = 6.0

    // Flat floor y = 0 from x = -2 to 3.5.
    world.append(.aabb(min: SIMD3(-2, -1.0, -w), max: SIMD3(3.5, 0.0, w)))

    // 30-deg walkable ramp: length 4.0 -> dx = 3.464, dy = 2.0.
    let rampStart = SIMD3<Float>(3.0, 0.0, 0)
    let rampLen: Float = 4.0
    let rampDx = rampLen * cos(30.0 * .pi / 180.0)
    let rampDy = rampLen * sin(30.0 * .pi / 180.0)
    world.append(.ramp(start: rampStart, length: rampLen, width: 2 * w, slopeDeg: 30.0, thickness: 0.6))

    // Landing at y = 2.0 from x = 3 + rampDx to 8.5.
    let xLand0 = rampStart.x + rampDx
    world.append(.aabb(min: SIMD3(xLand0, 0.0, -w), max: SIMD3(8.5, rampDy, w)))

    // 3 stairs, each 0.25 m tall, 0.70 m deep.
    for s in 0..<3 {
        let sx0 = 8.5 + Float(s) * 0.70
        let syTop = rampDy + Float(s + 1) * 0.25
        world.append(.aabb(min: SIMD3(sx0, 0.0, -w), max: SIMD3(sx0 + 0.75, syTop, w)))
    }

    // Top flat deck at y = 2.75 from x = 10.6 to 12.5.
    let yTop: Float = rampDy + 0.75
    world.append(.aabb(min: SIMD3(10.55, 0.0, -w), max: SIMD3(12.5, yTop, w)))

    // 25-deg downhill ramp from crest (12.5, 2.75), length 4.0 -> dx = 3.625, dy = -1.690.
    let downLen: Float = 4.0
    let downDx = downLen * cos(25.0 * .pi / 180.0)
    let downDy = -downLen * sin(25.0 * .pi / 180.0)
    let yLow = yTop + downDy
    world.append(.ramp(start: SIMD3(12.5, yTop, 0), length: downLen, width: 2 * w, slopeDeg: -25.0, thickness: 0.6))

    // Bottom flat run at yLow from x = 12.5 + downDx to 21.0.
    let xLow0 = 12.5 + downDx
    world.append(.aabb(min: SIMD3(xLow0 - 0.1, -1.0, -w), max: SIMD3(21.0, yLow, w)))

    // Steep 60-deg non-walkable wall starting at x = 18.6, y = yLow.
    world.append(.ramp(start: SIMD3(18.6, yLow, 0), length: 3.0, width: 2 * w, slopeDeg: 60.0, thickness: 0.6))

    // Visual 2D polyline of the top terrain profile for render.py.
    let profile: [[Float]] = [
        [0.0, 0.0],
        [3.0, 0.0],
        [xLand0, rampDy],
        [8.5, rampDy],
        [8.5, rampDy + 0.25], [9.2, rampDy + 0.25],
        [9.2, rampDy + 0.50], [9.9, rampDy + 0.50],
        [9.9, yTop], [12.5, yTop],
        [xLow0, yLow],
        [18.6, yLow],
        [18.6 + 3.0 * cos(60.0 * .pi / 180.0), yLow + 3.0 * sin(60.0 * .pi / 180.0)],
    ]
    return (world, profile)
}

func runCourse(enableGroundSnap: Bool, steps: Int = 270, dt: Float = 1.0 / 60.0) -> (feet: [[Float]], grounded: [Bool], finalCenter: SIMD3<Float>) {
    let course = buildCourse()
    let cap = Capsule3D(center: SIMD3(0.8, 0.90, 0), radius: 0.35, halfHeight: 0.55)
    var ctrl = CharacterController3D(capsule: cap)
    ctrl.isGrounded = true

    var feet: [[Float]] = []
    var grounded: [Bool] = []
    for _ in 0..<steps {
        ctrl.move(wishVelocityXZ: SIMD3(4.5, 0, 0), jump: false, dt: dt, world: course.world, enableGroundSnap: enableGroundSnap)
        feet.append([ctrl.capsule.center.x, ctrl.capsule.feetY])
        grounded.append(ctrl.isGrounded)
    }
    return (feet, grounded, ctrl.capsule.center)
}

func dumpJSON() {
    let course = buildCourse()
    let withSnap = runCourse(enableGroundSnap: true)
    let noSnap = runCourse(enableGroundSnap: false)

    func fmtPts(_ pts: [[Float]]) -> String {
        "[" + pts.map { String(format: "[%.4f,%.4f]", $0[0], $0[1]) }.joined(separator: ",") + "]"
    }
    func fmtBools(_ arr: [Bool]) -> String {
        "[" + arr.map { $0 ? "1" : "0" }.joined(separator: ",") + "]"
    }

    let json = """
    {
      "profile": \(fmtPts(course.profile)),
      "snap_feet": \(fmtPts(withSnap.feet)),
      "snap_grounded": \(fmtBools(withSnap.grounded)),
      "nosnap_feet": \(fmtPts(noSnap.feet)),
      "nosnap_grounded": \(fmtBools(noSnap.grounded))
    }
    """
    print(json)
}

if CommandLine.arguments.contains("--dump") {
    dumpJSON()
    exit(0)
}

// 1. Flat ground landing from height y = 3.0 m.
do {
    let world: [Collider3D] = [.plane(point: .zero, normal: SIMD3(0, 1, 0))]
    var ctrl = CharacterController3D(capsule: Capsule3D(center: SIMD3(0, 3.0, 0), radius: 0.35, halfHeight: 0.55))
    for _ in 0..<90 { ctrl.move(wishVelocityXZ: .zero, dt: 1.0 / 60.0, world: world) }
    let feetErr = abs(ctrl.capsule.feetY)
    check(ctrl.isGrounded && feetErr < 0.015 && abs(ctrl.velocity.y) < 1e-4,
          String(format: "flat ground landing accurate (feetY=%.4f m, grounded=%@)", ctrl.capsule.feetY, "\(ctrl.isGrounded)"))
}

// 2. Walkable 30-deg ramp climbs smoothly to top landing and stays grounded.
do {
    let xLand: Float = 3.0 + 4.0 * cos(30.0 * .pi / 180.0)
    let world: [Collider3D] = [
        .aabb(min: SIMD3(-2, -1, -4), max: SIMD3(3.5, 0, 4)),
        .ramp(start: SIMD3(3.0, 0, 0), length: 4.0, width: 8.0, slopeDeg: 30.0, thickness: 0.6),
        .aabb(min: SIMD3(xLand, 0, -4), max: SIMD3(10.0, 2.0, 4)),
    ]
    var ctrl = CharacterController3D(capsule: Capsule3D(center: SIMD3(1.0, 0.90, 0), radius: 0.35, halfHeight: 0.55))
    ctrl.isGrounded = true
    var groundedCount = 0
    for _ in 0..<120 {
        ctrl.move(wishVelocityXZ: SIMD3(4.5, 0, 0), dt: 1.0 / 60.0, world: world)
        if ctrl.isGrounded { groundedCount += 1 }
    }
    let ratio = Float(groundedCount) / 120.0
    check(ctrl.capsule.center.x > 7.5 && abs(ctrl.capsule.feetY - 2.0) < 0.03 && ratio > 0.95,
          String(format: "30-deg walkable ramp climbed smoothly (x=%.2f, feetY=%.3f, grounded=%.0f%%)", ctrl.capsule.center.x, ctrl.capsule.feetY, ratio * 100))
}

// 3. Steep 60-deg wall/slope blocks climbing without creeping upward.
do {
    let world: [Collider3D] = [
        .plane(point: .zero, normal: SIMD3(0, 1, 0)),
        .ramp(start: SIMD3(2.0, 0, 0), length: 4.0, width: 8.0, slopeDeg: 60.0, thickness: 0.6),
    ]
    var ctrl = CharacterController3D(capsule: Capsule3D(center: SIMD3(0.5, 0.90, 0), radius: 0.35, halfHeight: 0.55))
    ctrl.isGrounded = true
    for _ in 0..<120 {
        ctrl.move(wishVelocityXZ: SIMD3(5.0, 0, 0), dt: 1.0 / 60.0, world: world)
    }
    check(ctrl.capsule.center.x < 2.2 && ctrl.capsule.feetY < 0.15,
          String(format: "60-deg steep slope blocks climb (stopped at x=%.3f, feetY=%.3f)", ctrl.capsule.center.x, ctrl.capsule.feetY))
}

// 4. Stair auto-step-up climbs 3 steps (0.25 m each <= 0.35 m stepHeight).
do {
    var world: [Collider3D] = [.aabb(min: SIMD3(-2, -1, -4), max: SIMD3(2.0, 0.0, 4))]
    for s in 0..<3 {
        let sx = 2.0 + Float(s) * 0.70
        world.append(.aabb(min: SIMD3(sx, -1, -4), max: SIMD3(sx + 0.75, Float(s + 1) * 0.25, 4)))
    }
    world.append(.aabb(min: SIMD3(4.1, -1, -4), max: SIMD3(8.0, 0.75, 4)))

    var ctrl = CharacterController3D(capsule: Capsule3D(center: SIMD3(0.5, 0.90, 0), radius: 0.35, halfHeight: 0.55))
    ctrl.isGrounded = true
    for _ in 0..<110 {
        ctrl.move(wishVelocityXZ: SIMD3(4.0, 0, 0), dt: 1.0 / 60.0, world: world)
    }
    check(ctrl.capsule.center.x > 4.5 && abs(ctrl.capsule.feetY - 0.75) < 0.03,
          String(format: "auto-step-up climbed 3 x 0.25 m stairs (x=%.2f, feetY=%.3f)", ctrl.capsule.center.x, ctrl.capsule.feetY))
}

// 5. Too-tall step (0.55 m > 0.35 m stepHeight) is blocked.
do {
    let world: [Collider3D] = [
        .aabb(min: SIMD3(-2, -1, -4), max: SIMD3(2.0, 0.0, 4)),
        .aabb(min: SIMD3(2.0, -1, -4), max: SIMD3(6.0, 0.55, 4)),
    ]
    var ctrl = CharacterController3D(capsule: Capsule3D(center: SIMD3(0.5, 0.90, 0), radius: 0.35, halfHeight: 0.55))
    ctrl.isGrounded = true
    for _ in 0..<90 {
        ctrl.move(wishVelocityXZ: SIMD3(4.0, 0, 0), dt: 1.0 / 60.0, world: world)
    }
    check(ctrl.capsule.center.x < 1.8 && ctrl.capsule.feetY < 0.05,
          String(format: "too-tall 0.55 m step blocked (x=%.3f, feetY=%.3f)", ctrl.capsule.center.x, ctrl.capsule.feetY))
}

// 6. Low ceiling blocks auto-step-up when headroom is insufficient.
do {
    // Capsule height is 1.80 m. Step rises 0.25 m; ceiling at y = 1.95 m leaves only 1.70 m above step.
    let world: [Collider3D] = [
        .aabb(min: SIMD3(-2, -1, -4), max: SIMD3(2.0, 0.0, 4)),
        .aabb(min: SIMD3(2.0, -1, -4), max: SIMD3(6.0, 0.25, 4)),
        .aabb(min: SIMD3(1.5, 1.95, -4), max: SIMD3(6.0, 2.50, 4)),
    ]
    var ctrl = CharacterController3D(capsule: Capsule3D(center: SIMD3(0.5, 0.90, 0), radius: 0.35, halfHeight: 0.55))
    ctrl.isGrounded = true
    for _ in 0..<90 {
        ctrl.move(wishVelocityXZ: SIMD3(4.0, 0, 0), dt: 1.0 / 60.0, world: world)
    }
    check(ctrl.capsule.center.x < 1.85 && ctrl.capsule.feetY < 0.05,
          String(format: "low ceiling blocks step-up (x=%.3f, feetY=%.3f)", ctrl.capsule.center.x, ctrl.capsule.feetY))
}

// 7 & 8. Ground snap keeps feet planted over crest downhill vs floating without ground snap.
do {
    let withSnap = runCourse(enableGroundSnap: true, steps: 260)
    let noSnap = runCourse(enableGroundSnap: false, steps: 260)

    // Inspect downhill crest zone x in [12.5, 16.0].
    var snapAir = 0
    var snapTotal = 0
    var noSnapAir = 0
    var noSnapTotal = 0
    for i in withSnap.feet.indices {
        let x = withSnap.feet[i][0]
        if x >= 12.5 && x <= 16.0 {
            snapTotal += 1
            if !withSnap.grounded[i] { snapAir += 1 }
        }
    }
    for i in noSnap.feet.indices {
        let x = noSnap.feet[i][0]
        if x >= 12.5 && x <= 16.0 {
            noSnapTotal += 1
            if !noSnap.grounded[i] { noSnapAir += 1 }
        }
    }
    let snapGroundPct = Float(snapTotal - snapAir) / Float(max(1, snapTotal)) * 100.0
    check(snapTotal > 20 && snapAir == 0,
          String(format: "ground snap keeps feet planted over downhill crest (grounded=%.0f%%, airSteps=%d/%d)", snapGroundPct, snapAir, snapTotal))
    check(noSnapTotal > 20 && noSnapAir >= 5,
          String(format: "without ground snap character briefly floats off crest (airSteps=%d/%d)", noSnapAir, noSnapTotal))
}

// 9. Wall corner slide: walking diagonally into a 90-deg corner slides cleanly without snagging or tunneling.
do {
    let world: [Collider3D] = [
        .plane(point: .zero, normal: SIMD3(0, 1, 0)),
        .aabb(min: SIMD3(2.0, 0, -5), max: SIMD3(3.0, 3.0, 5)),   // +X wall at x = 2.0
        .aabb(min: SIMD3(-5, 0, 2.0), max: SIMD3(5, 3.0, 3.0)),   // +Z wall at z = 2.0
    ]
    var ctrl = CharacterController3D(capsule: Capsule3D(center: SIMD3(0, 0.90, 0), radius: 0.35, halfHeight: 0.55))
    ctrl.isGrounded = true
    for _ in 0..<120 {
        ctrl.move(wishVelocityXZ: SIMD3(4.0, 0, 2.5), dt: 1.0 / 60.0, world: world)
    }
    let p = ctrl.capsule.center
    let finite = p.x.isFinite && p.y.isFinite && p.z.isFinite
    // Must stay on near side of both walls (x <= 1.67, z <= 1.67) and reach the corner (x > 1.5, z > 1.5).
    check(finite && p.x > 1.5 && p.x <= 1.68 && p.z > 1.5 && p.z <= 1.68,
          String(format: "90-deg wall corner slide stops cleanly at corner (x=%.3f, z=%.3f)", p.x, p.z))
}

// 10. Anti-tunneling: fast horizontal sprint (25 m/s) against thin 0.2 m wall never passes through.
do {
    let world: [Collider3D] = [
        .plane(point: .zero, normal: SIMD3(0, 1, 0)),
        .aabb(min: SIMD3(2.0, 0, -4), max: SIMD3(2.2, 3.0, 4)),
    ]
    var ctrl = CharacterController3D(capsule: Capsule3D(center: SIMD3(0.5, 0.90, 0), radius: 0.35, halfHeight: 0.55))
    ctrl.isGrounded = true
    for _ in 0..<30 {
        ctrl.move(wishVelocityXZ: SIMD3(25.0, 0, 0), dt: 1.0 / 60.0, world: world)
    }
    check(ctrl.capsule.center.x < 1.70,
          String(format: "anti-tunneling stops 25 m/s sprint at thin wall (x=%.3f < 1.70)", ctrl.capsule.center.x))
}

// 11. Jump breaks ground snap and reaches expected apex height v^2 / (2g).
do {
    let world: [Collider3D] = [.plane(point: .zero, normal: SIMD3(0, 1, 0))]
    var ctrl = CharacterController3D(capsule: Capsule3D(center: SIMD3(0, 0.90, 0), radius: 0.35, halfHeight: 0.55))
    ctrl.isGrounded = true
    var apex: Float = 0
    for i in 0..<60 {
        ctrl.move(wishVelocityXZ: .zero, jump: i == 0, dt: 1.0 / 60.0, world: world, enableGroundSnap: true)
        apex = max(apex, ctrl.capsule.feetY)
    }
    let theoryApex = (ctrl.config.jumpSpeed * ctrl.config.jumpSpeed) / (2.0 * ctrl.config.gravity)
    check(abs(apex - theoryApex) / theoryApex < 0.08,
          String(format: "jump breaks ground snap cleanly (apex=%.3f m vs theory %.3f m)", apex, theoryApex))
}

// 12. Determinism: two identical obstacle-course runs produce bit-identical final centers.
do {
    let r1 = runCourse(enableGroundSnap: true, steps: 270)
    let r2 = runCourse(enableGroundSnap: true, steps: 270)
    check(r1.finalCenter == r2.finalCenter && r1.grounded == r2.grounded,
          String(format: "deterministic controller yields bit-identical pose (%.3f, %.3f, %.3f)", r1.finalCenter.x, r1.finalCenter.y, r1.finalCenter.z))
}

// Micro-benchmark: full obstacle course (10 colliders) x 2000 ticks.
do {
    let course = buildCourse()
    var ctrl = CharacterController3D(capsule: Capsule3D(center: SIMD3(0.8, 0.90, 0), radius: 0.35, halfHeight: 0.55))
    ctrl.isGrounded = true
    let t0 = Date().timeIntervalSinceReferenceDate
    for i in 0..<2000 {
        let vx: Float = (i % 400 < 200) ? 4.5 : -4.5
        ctrl.move(wishVelocityXZ: SIMD3(vx, 0, 0), dt: 1.0 / 60.0, world: course.world)
    }
    let ms = (Date().timeIntervalSinceReferenceDate - t0) * 1000.0
    print(String(format: "BENCH (Apple Silicon laptop class): 10-collider 3D course x 2000 steps = %.2f ms (%.4f ms/step)", ms, ms / 2000.0))
}

if failed > 0 {
    print("\(failed) check(s) FAILED, \(passed) passed")
    exit(1)
}
print("(\(passed)/\(passed)) all checks PASS")
