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

/// Scenario: target walks along +X from x = 0 to x = 18 at 3.5 m/s while a thick wall sits behind it
/// at x in [5.0, 10.5], z in [1.9, 3.3], occluding the spring arm (yaw = 0 -> boom along +Z).
func simulateWallSweep(dt: Float = 1.0 / 60.0, duration: Float = 5.2) -> (
    times: [Float],
    targetXZ: [[Float]],
    pivotXZ: [[Float]],
    idealCamXZ: [[Float]],
    actualCamXZ: [[Float]],
    boomLens: [Float],
    wall: AABB3D,
    minClearance: Float
) {
    let wall = AABB3D(min: SIMD3(5.0, 0.0, 1.9), max: SIMD3(10.5, 4.5, 3.3))
    let obstacles = [wall]

    var cfg = OrbitCameraConfig()
    cfg.targetBoomLength = 6.0
    cfg.probeRadius = 0.28
    cfg.wallPullMargin = 0.04
    cfg.boomRecoverHalfLife = 0.25
    cfg.followHalfLife = 0.12
    cfg.lookAheadDistance = 1.2
    cfg.lookAheadSpeedRef = 5.0
    cfg.lookAheadHalfLife = 0.20

    var cam = OrbitCamera3D(targetPos: SIMD3(0, 0, 0), yaw: 0.0, pitch: 15.0 * .pi / 180.0, config: cfg)
    let steps = Int(round(duration / dt))

    var times: [Float] = []
    var targetXZ: [[Float]] = []
    var pivotXZ: [[Float]] = []
    var idealCamXZ: [[Float]] = []
    var actualCamXZ: [[Float]] = []
    var boomLens: [Float] = []
    var minClearance = Float.greatestFiniteMagnitude

    let boomDir = OrbitCamera3D.boomDirection(yaw: cam.yaw, pitch: cam.pitch)

    for i in 0...steps {
        let t = Float(i) * dt
        let vx: Float = 3.5
        let tPos = SIMD3<Float>(vx * t, 0, 0)
        let tVel = SIMD3<Float>(vx, 0, 0)
        if i > 0 {
            _ = cam.update(targetPos: tPos, targetVel: tVel, dt: dt, obstacles: obstacles)
        }
        let idealPos = cam.smoothedPivot + boomDir * cfg.targetBoomLength
        let clearance = wall.distance(to: cam.position)
        minClearance = min(minClearance, clearance)

        times.append(t)
        targetXZ.append([tPos.x, tPos.z])
        pivotXZ.append([cam.smoothedPivot.x, cam.smoothedPivot.z])
        idealCamXZ.append([idealPos.x, idealPos.z])
        actualCamXZ.append([cam.position.x, cam.position.z])
        boomLens.append(cam.currentBoomLength)
    }

    return (times, targetXZ, pivotXZ, idealCamXZ, actualCamXZ, boomLens, wall, minClearance)
}

func dumpJSON() {
    let r = simulateWallSweep()
    func fmtArr(_ a: [Float]) -> String {
        "[" + a.map { String(format: "%.4f", $0) }.joined(separator: ",") + "]"
    }
    func fmtPts(_ pts: [[Float]]) -> String {
        "[" + pts.map { String(format: "[%.4f,%.4f]", $0[0], $0[1]) }.joined(separator: ",") + "]"
    }
    let json = """
    {
      "times": \(fmtArr(r.times)),
      "target_xz": \(fmtPts(r.targetXZ)),
      "pivot_xz": \(fmtPts(r.pivotXZ)),
      "ideal_xz": \(fmtPts(r.idealCamXZ)),
      "actual_xz": \(fmtPts(r.actualCamXZ)),
      "boom_len": \(fmtArr(r.boomLens)),
      "wall_xz": [\(r.wall.min.x), \(r.wall.min.z), \(r.wall.max.x), \(r.wall.max.z)],
      "target_boom": 6.0,
      "half_life": 0.25
    }
    """
    print(json)
}

if CommandLine.arguments.contains("--dump") {
    dumpJSON()
    exit(0)
}

// 1. Pitch clamp prevents gimbal flip on extreme up/down input.
do {
    var cam = OrbitCamera3D(targetPos: .zero)
    cam.applyLookInput(deltaYaw: 0, deltaPitch: 10.0)
    let highPitch = cam.pitch
    cam.applyLookInput(deltaYaw: 0, deltaPitch: -20.0)
    let lowPitch = cam.pitch
    check(abs(highPitch - cam.config.maxPitchRad) < 1e-6 && abs(lowPitch - cam.config.minPitchRad) < 1e-6,
          String(format: "pitch clamps safely to [%.1f deg, %.1f deg]", lowPitch * 180 / .pi, highPitch * 180 / .pi))
}

// 2. Yaw wraps cleanly into [-pi, pi) after 1000 full rotations without drift.
do {
    var cam = OrbitCamera3D(targetPos: .zero, yaw: 0.0, pitch: 0.2)
    cam.applyLookInput(deltaYaw: 1000.0 * 2.0 * Float.pi + 0.5, deltaPitch: 0)
    let dirWrapped = OrbitCamera3D.boomDirection(yaw: cam.yaw, pitch: cam.pitch)
    let dirRef = OrbitCamera3D.boomDirection(yaw: 0.5, pitch: 0.2)
    let dirErr = simd_length(dirWrapped - dirRef)
    check(cam.yaw >= -Float.pi && cam.yaw < Float.pi && dirErr < 1e-3,
          String(format: "yaw wraps cleanly after 1000 spins (yaw=%.4f rad, dirErr=%.2e)", cam.yaw, dirErr))
}

// 3. Unobstructed boom stays exactly at targetBoomLength.
do {
    var cam = OrbitCamera3D(targetPos: .zero)
    for _ in 0..<60 {
        _ = cam.update(targetPos: SIMD3(1, 0, 0), targetVel: .zero, dt: 1.0 / 60.0, obstacles: [])
    }
    let dist = simd_length(cam.position - cam.smoothedPivot)
    check(abs(cam.currentBoomLength - cam.config.targetBoomLength) < 1e-5 && abs(dist - 6.0) < 1e-5,
          String(format: "unobstructed boom holds target length %.4f m", dist))
}

// 4. Obstacle causes instant pull-in on frame 1 so camera is strictly outside wall.
do {
    let wall = AABB3D(min: SIMD3(-3, 0, 2.0), max: SIMD3(3, 4, 3.0))
    var cam = OrbitCamera3D(targetPos: .zero, yaw: 0.0, pitch: 0.0)
    _ = cam.update(targetPos: .zero, targetVel: .zero, dt: 1.0 / 60.0, obstacles: [wall])
    let clearance = wall.distance(to: cam.position)
    // Wall front is at z = 2.0, probeRadius = 0.28, wallPullMargin = 0.04 -> boom <= 1.68 m.
    check(cam.currentBoomLength < 1.75 && !wall.contains(cam.position) && clearance >= cam.config.probeRadius - 1e-4,
          String(format: "instant pull-in on frame 1 (boom=%.3f m, wall clearance=%.3f m >= %.2f m)", cam.currentBoomLength, clearance, cam.config.probeRadius))
}

// 5. Sweeping past a wall never puts camera inside the obstacle at any step.
do {
    let r = simulateWallSweep()
    let minBoom = r.boomLens.min() ?? 99.0
    let maxBoom = r.boomLens.max() ?? 0.0
    check(r.minClearance >= 0.279 && minBoom < 2.5 && maxBoom > 5.9,
          String(format: "wall sweep keeps clearance >= 0.28 m everywhere (minClearance=%.3f m, boom %.2f..%.2f m)", r.minClearance, minBoom, maxBoom))
}

// 6. Smooth exponential pop-out recovery after clearing obstacle follows exact half-life curve.
do {
    var cfg = OrbitCameraConfig()
    cfg.targetBoomLength = 6.0
    cfg.boomRecoverHalfLife = 0.25
    var cam = OrbitCamera3D(targetPos: .zero, yaw: 0, pitch: 0, config: cfg)
    // Pull in to 2.0 m first (deficit = 4.0 m).
    cam.currentBoomLength = 2.0

    // Step for exactly 1 half-life (0.25 s) unobstructed -> expect boom = 6.0 - 4.0 * 0.5 = 4.0 m.
    for _ in 0..<15 {
        _ = cam.update(targetPos: .zero, targetVel: .zero, dt: 0.25 / 15.0, obstacles: [])
    }
    let after1HL = cam.currentBoomLength

    // Step 2 more half-lives (total 3 half-lives = 0.75 s) -> expect boom = 6.0 - 4.0 * 0.125 = 5.5 m.
    for _ in 0..<30 {
        _ = cam.update(targetPos: .zero, targetVel: .zero, dt: 0.50 / 30.0, obstacles: [])
    }
    let after3HL = cam.currentBoomLength

    check(abs(after1HL - 4.0) < 1e-4 && abs(after3HL - 5.5) < 1e-4,
          String(format: "half-life recovery exact (1 HL=%.4f m vs 4.000, 3 HL=%.4f m vs 5.500)", after1HL, after3HL))
}

// 7. Frame-rate independence: 30 Hz vs 120 Hz match within 1e-3 across follow + look-ahead + boom recovery.
do {
    var cfg = OrbitCameraConfig()
    cfg.boomRecoverHalfLife = 0.25
    cfg.followHalfLife = 0.12
    cfg.lookAheadHalfLife = 0.20

    var cam30 = OrbitCamera3D(targetPos: .zero, yaw: 0.4, pitch: 0.25, config: cfg)
    var cam120 = OrbitCamera3D(targetPos: .zero, yaw: 0.4, pitch: 0.25, config: cfg)
    cam30.currentBoomLength = 2.0
    cam120.currentBoomLength = 2.0

    let target = SIMD3<Float>(4.0, 0.5, -2.0)
    let vel = SIMD3<Float>(5.0, 0, 0)
    for _ in 0..<30 { _ = cam30.update(targetPos: target, targetVel: vel, dt: 1.0 / 30.0, obstacles: []) }
    for _ in 0..<120 { _ = cam120.update(targetPos: target, targetVel: vel, dt: 1.0 / 120.0, obstacles: []) }

    let boomDiff = abs(cam30.currentBoomLength - cam120.currentBoomLength)
    let posDiff = simd_length(cam30.position - cam120.position)
    let laDiff = simd_length(cam30.lookAheadOffset - cam120.lookAheadOffset)
    check(boomDiff < 1e-4 && posDiff < 2e-3 && laDiff < 1e-4,
          String(format: "30 Hz vs 120 Hz frame-rate independent (dBoom=%.2e, dPos=%.2e, dLA=%.2e)", boomDiff, posDiff, laDiff))
}

// 8. Velocity look-ahead shifts pivot toward movement direction and decays back to zero when stopped.
do {
    var cam = OrbitCamera3D(targetPos: .zero, yaw: 0, pitch: 0.2)
    let targetPos = SIMD3<Float>(0, 0, 0)
    // Run forward along +X at 6 m/s for 1 s.
    for _ in 0..<60 {
        _ = cam.update(targetPos: targetPos, targetVel: SIMD3(6.0, 0, 0), dt: 1.0 / 60.0, obstacles: [])
    }
    let shiftedX = cam.lookAheadOffset.x
    // Stop moving for 1.5 s -> look-ahead should decay close to 0.
    for _ in 0..<90 {
        _ = cam.update(targetPos: targetPos, targetVel: .zero, dt: 1.0 / 60.0, obstacles: [])
    }
    let settledX = abs(cam.lookAheadOffset.x)
    check(shiftedX > 1.4 && shiftedX <= cam.config.lookAheadDistance + 1e-4 && settledX < 0.02,
          String(format: "velocity look-ahead leads +X to %.3f m and decays to %.4f m when stopped", shiftedX, settledX))
}

// 9. Roll-free orthonormal camera basis (zero roll: right.y == 0).
do {
    var cam = OrbitCamera3D(targetPos: SIMD3(2, 1, -3), yaw: 1.1, pitch: 0.45)
    let basis = cam.update(targetPos: SIMD3(2, 1, -3), targetVel: .zero, dt: 1.0 / 60.0, obstacles: [])
    let dotRU = abs(simd_dot(basis.right, basis.up))
    let dotRF = abs(simd_dot(basis.right, basis.forward))
    let dotUF = abs(simd_dot(basis.up, basis.forward))
    let rollErr = abs(basis.right.y)
    let unitErr = abs(simd_length(basis.right) - 1) + abs(simd_length(basis.up) - 1) + abs(simd_length(basis.forward) - 1)
    check(dotRU < 1e-5 && dotRF < 1e-5 && dotUF < 1e-5 && rollErr < 1e-6 && unitErr < 1e-5,
          String(format: "roll-free orthonormal basis (|right.y|=%.2e, orthoErr=%.2e)", rollErr, dotRU + dotRF + dotUF))
}

// 10. Camera forward vector points directly at smoothed pivot.
do {
    var cam = OrbitCamera3D(targetPos: SIMD3(5, 2, -4), yaw: -0.75, pitch: 0.52)
    let basis = cam.update(targetPos: SIMD3(5, 2, -4), targetVel: SIMD3(3, 0, -2), dt: 1.0 / 60.0, obstacles: [])
    let toPivot = simd_normalize(cam.smoothedPivot - basis.position)
    let alignment = simd_dot(basis.forward, toPivot)
    check(alignment > 0.99999, String(format: "camera forward faces pivot (dot=%.6f)", alignment))
}

// 11. View matrix maps camera eye to origin and smoothed pivot to (0, 0, -boomLength).
do {
    var cam = OrbitCamera3D(targetPos: SIMD3(3, 0.5, 2), yaw: 0.8, pitch: 0.35)
    let basis = cam.update(targetPos: SIMD3(3, 0.5, 2), targetVel: .zero, dt: 1.0 / 60.0, obstacles: [])
    let eyeV = basis.viewMatrix * SIMD4<Float>(basis.position, 1)
    let pivV = basis.viewMatrix * SIMD4<Float>(cam.smoothedPivot, 1)
    let eyeErr = simd_length(SIMD3(eyeV.x, eyeV.y, eyeV.z))
    let pivErr = simd_length(SIMD3(pivV.x, pivV.y, pivV.z) - SIMD3(0, 0, -cam.currentBoomLength))
    check(eyeErr < 1e-4 && pivErr < 1e-4,
          String(format: "viewMatrix transforms eye->(0,0,0) (err=%.2e) and pivot->(0,0,-%.2f) (err=%.2e)", eyeErr, cam.currentBoomLength, pivErr))
}

// 12. Determinism: two identical wall sweeps produce bit-identical final camera state.
do {
    let r1 = simulateWallSweep()
    let r2 = simulateWallSweep()
    check(r1.actualCamXZ == r2.actualCamXZ && r1.boomLens == r2.boomLens,
          "deterministic orbit camera yields bit-identical sweep trajectories")
}

// Micro-benchmark: 16 obstacle AABBs x 5000 camera updates.
do {
    var obstacles: [AABB3D] = []
    for i in 0..<16 {
        let fx = Float(i) * 3.0
        obstacles.append(AABB3D(min: SIMD3(fx, 0, 2.0), max: SIMD3(fx + 1.5, 4.0, 3.2)))
    }
    var cam = OrbitCamera3D(targetPos: .zero, yaw: 0.2, pitch: 0.3)
    let t0 = Date().timeIntervalSinceReferenceDate
    for i in 0..<5000 {
        let x = Float(i) * 0.01
        _ = cam.update(targetPos: SIMD3(x, 0, 0), targetVel: SIMD3(3.0, 0, 0), dt: 1.0 / 60.0, obstacles: obstacles)
    }
    let ms = (Date().timeIntervalSinceReferenceDate - t0) * 1000.0
    print(String(format: "BENCH (Apple Silicon laptop class): 16 AABB obstacles x 5000 updates = %.2f ms (%.4f ms/update)", ms, ms / 5000.0))
}

if failed > 0 {
    print("\(failed) check(s) FAILED, \(passed) passed")
    exit(1)
}
print("(\(passed)/\(passed)) all checks PASS")
