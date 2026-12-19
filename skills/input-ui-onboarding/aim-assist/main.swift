import Foundation
import simd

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

func targetAt(angleDeg: Double, distance: Double, id: Int, elevDeg: Double = 0.0) -> AimTarget {
    let yaw = angleDeg * Double.pi / 180.0
    let pitch = elevDeg * Double.pi / 180.0
    let x = distance * cos(pitch) * sin(yaw)
    let y = distance * sin(pitch)
    let z = distance * cos(pitch) * cos(yaw)
    return AimTarget(id: id, position: SIMD3<Double>(x, y, z))
}

func dumpDataForPlot() {
    let cfg = AimAssistConfig()
    let ctrl = AimAssistController(config: cfg)

    var angleRows: [[String: Double]] = []
    for i in 0...150 {
        let ang = Double(i) * 0.1
        angleRows.append([
            "angleDeg": ang,
            "slowdown": ctrl.slowdownCurve(angleDeg: ang, distWeight: 1.0),
            "pull": ctrl.pullCurve(angleDeg: ang, distWeight: 1.0),
            "bullet": ang <= cfg.bulletConeDeg ? 1.0 : 0.0
        ])
    }

    let sampleTargets: [[String: Any]] = [
        ["label": "T1 (bullet snap)", "angleDeg": 1.8, "dist": 22.0, "status": "bullet"],
        ["label": "T2 (pull + slow)", "angleDeg": -6.2, "dist": 30.0, "status": "pull"],
        ["label": "T3 (slow only)", "angleDeg": 10.2, "dist": 18.0, "status": "slow"],
        ["label": "T4 (out of range)", "angleDeg": 1.5, "dist": 60.0, "status": "ignored"]
    ]

    let payload: [String: Any] = [
        "slowdownConeDeg": cfg.slowdownConeDeg,
        "pullConeDeg": cfg.pullConeDeg,
        "bulletConeDeg": cfg.bulletConeDeg,
        "minSlowdown": cfg.minSlowdownMultiplier,
        "minRange": cfg.minRange,
        "optimalMinRange": cfg.optimalMinRange,
        "optimalMaxRange": cfg.optimalMaxRange,
        "maxRange": cfg.maxRange,
        "curves": angleRows,
        "targets": sampleTargets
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

let origin = SIMD3<Double>(0, 0, 0)
let forward = SIMD3<Double>(0, 0, 1)

// 1. Intensity 0 disables slowdown, pull, and bullet magnetism
do {
    let ctrl = AimAssistController(config: AimAssistConfig(intensity: 0.0))
    let t = targetAt(angleDeg: 1.0, distance: 20.0, id: 1)
    let res = ctrl.evaluate(origin: origin, aimForward: forward, lookInput: SIMD2<Double>(1.0, 0.0), dt: 1.0 / 60.0, targets: [t])
    check(approx(res.slowdownMultiplier, 1.0) &&
          res.rotationalPullDeltaDeg == .zero &&
          !res.bulletMagnetized &&
          res.lockedTargetID == nil,
          "Intensity 0 disables slowdown, rotational pull, and bullet magnetism")
}

// 2. Reticle slows inside outer cone and returns to 1.0 outside cone
do {
    let ctrl = AimAssistController()
    let centerT = targetAt(angleDeg: 0.0, distance: 20.0, id: 1)
    let midT = targetAt(angleDeg: 6.0, distance: 20.0, id: 2)
    let outT = targetAt(angleDeg: 14.0, distance: 20.0, id: 3)

    let rCenter = ctrl.evaluate(origin: origin, aimForward: forward, lookInput: SIMD2<Double>(10.0, 0.0), dt: 1.0 / 60.0, targets: [centerT])
    ctrl.resetLock()
    let rMid = ctrl.evaluate(origin: origin, aimForward: forward, lookInput: SIMD2<Double>(10.0, 0.0), dt: 1.0 / 60.0, targets: [midT])
    ctrl.resetLock()
    let rOut = ctrl.evaluate(origin: origin, aimForward: forward, lookInput: SIMD2<Double>(10.0, 0.0), dt: 1.0 / 60.0, targets: [outT])

    check(approx(rCenter.slowdownMultiplier, 0.42, eps: 1e-4) &&
          approx(rMid.slowdownMultiplier, 0.71, eps: 1e-3) &&
          approx(rOut.slowdownMultiplier, 1.0, eps: 1e-4) &&
          approx(rCenter.adjustedLookDelta.x, 4.2, eps: 1e-3),
          String(format: "Reticle slowdown scales smoothly (0 deg=%.2f, 6 deg=%.2f, 14 deg=%.2f)",
                 rCenter.slowdownMultiplier, rMid.slowdownMultiplier, rOut.slowdownMultiplier))
}

// 3. No rotational pull when player aim input is zero (idle never auto-locks)
do {
    let ctrl = AimAssistController()
    let t = targetAt(angleDeg: 4.0, distance: 20.0, id: 1)
    let res = ctrl.evaluate(origin: origin, aimForward: forward, lookInput: .zero, dt: 1.0 / 60.0, targets: [t])
    check(res.rotationalPullDeltaDeg == .zero && res.pullStrengthNormalized > 0.4,
          "Zero look input produces zero rotational pull while still computing curve")
}

// 4. Active player input engages rotational pull toward target
do {
    let ctrl = AimAssistController()
    let t = targetAt(angleDeg: 4.0, distance: 20.0, id: 1)
    let res = ctrl.evaluate(origin: origin, aimForward: forward, lookInput: SIMD2<Double>(0.4, 0.0), dt: 1.0 / 60.0, targets: [t])
    check(res.rotationalPullDeltaDeg.x > 0.1 && abs(res.rotationalPullDeltaDeg.y) < 1e-6,
          String(format: "Active look input pulls reticle toward target (+%.3f deg yaw in 16.7 ms)", res.rotationalPullDeltaDeg.x))
}

// 5. Clamped rotational pull never overshoots target center even on huge dt
do {
    let ctrl = AimAssistController()
    let t = targetAt(angleDeg: 0.35, distance: 20.0, id: 1)
    let res = ctrl.evaluate(origin: origin, aimForward: forward, lookInput: SIMD2<Double>(1.0, 0.0), dt: 0.5, targets: [t])
    let pullMag = simd_length(res.rotationalPullDeltaDeg)
    check(approx(pullMag, 0.35, eps: 1e-4) && pullMag <= 0.35 + 1e-6,
          String(format: "Clamped pull caps cleanly at remaining angle (%.4f deg <= 0.35 deg)", pullMag))
}

// 6. Bullet magnetism snaps within inner cone and leaves aim raw outside
do {
    let ctrl = AimAssistController()
    let insideT = targetAt(angleDeg: 2.4, distance: 20.0, id: 1)
    let outsideT = targetAt(angleDeg: 3.6, distance: 20.0, id: 2)

    let rIn = ctrl.evaluate(origin: origin, aimForward: forward, lookInput: .zero, dt: 1.0 / 60.0, targets: [insideT])
    ctrl.resetLock()
    let rOut = ctrl.evaluate(origin: origin, aimForward: forward, lookInput: .zero, dt: 1.0 / 60.0, targets: [outsideT])

    let dirToInside = simd_normalize(insideT.position - origin)
    let dotSnap = simd_dot(rIn.bulletDirection, dirToInside)
    let dotRaw = simd_dot(rOut.bulletDirection, forward)

    check(rIn.bulletMagnetized && approx(dotSnap, 1.0, eps: 1e-6) &&
          !rOut.bulletMagnetized && approx(dotRaw, 1.0, eps: 1e-6),
          "Bullet magnetism snaps ray inside 3.0 deg inner cone and misses outside")
}

// 7. Distance beyond maxRange drops assist to zero
do {
    let ctrl = AimAssistController()
    let farT = targetAt(angleDeg: 1.0, distance: 60.0, id: 1) // maxRange = 55 m
    let falloffT = targetAt(angleDeg: 1.0, distance: 45.0, id: 2) // halfway in [35, 55]

    let rFar = ctrl.evaluate(origin: origin, aimForward: forward, lookInput: SIMD2<Double>(1.0, 0.0), dt: 1.0 / 60.0, targets: [farT])
    let rMid = ctrl.evaluate(origin: origin, aimForward: forward, lookInput: SIMD2<Double>(1.0, 0.0), dt: 1.0 / 60.0, targets: [falloffT])

    check(rFar.lockedTargetID == nil && approx(rFar.slowdownMultiplier, 1.0) && !rFar.bulletMagnetized &&
          approx(rMid.distanceWeight, 0.5, eps: 1e-4),
          String(format: "Distance > maxRange disables assist; midpoint falloff weight = %.2f", rMid.distanceWeight))
}

// 8. Point-blank distance below minRange drops assist to zero
do {
    let ctrl = AimAssistController()
    let nearT = targetAt(angleDeg: 2.0, distance: 1.5, id: 1) // minRange = 2.0 m
    let res = ctrl.evaluate(origin: origin, aimForward: forward, lookInput: SIMD2<Double>(1.0, 0.0), dt: 1.0 / 60.0, targets: [nearT])
    check(res.lockedTargetID == nil && approx(res.slowdownMultiplier, 1.0) && res.rotationalPullDeltaDeg == .zero,
          "Point-blank target below minRange (1.5 m < 2.0 m) disables assist")
}

// 9. Target-switch hysteresis prevents flicker between two close enemies
do {
    let ctrl = AimAssistController()
    // Frame 1: Target 1 at 3.0 deg, Target 2 at 3.8 deg -> locks Target 1
    let f1 = ctrl.evaluate(
        origin: origin,
        aimForward: forward,
        lookInput: SIMD2<Double>(0.2, 0.0),
        dt: 1.0 / 60.0,
        targets: [
            targetAt(angleDeg: 3.0, distance: 20.0, id: 1),
            targetAt(angleDeg: -3.8, distance: 20.0, id: 2)
        ]
    )
    // Frame 2: Targets cross slightly (T1 now 4.2 deg, T2 now 3.2 deg -> diff 1.0 deg < 2.5 deg hysteresis) -> stays on T1
    let f2 = ctrl.evaluate(
        origin: origin,
        aimForward: forward,
        lookInput: SIMD2<Double>(0.2, 0.0),
        dt: 1.0 / 60.0,
        targets: [
            targetAt(angleDeg: 4.2, distance: 20.0, id: 1),
            targetAt(angleDeg: -3.2, distance: 20.0, id: 2)
        ]
    )
    // Frame 3: T2 is clearly closer (T1 at 7.0 deg, T2 at 2.0 deg -> diff 5.0 deg > 2.5 deg) -> switches to T2
    let f3 = ctrl.evaluate(
        origin: origin,
        aimForward: forward,
        lookInput: SIMD2<Double>(0.2, 0.0),
        dt: 1.0 / 60.0,
        targets: [
            targetAt(angleDeg: 7.0, distance: 20.0, id: 1),
            targetAt(angleDeg: -2.0, distance: 20.0, id: 2)
        ]
    )
    check(f1.lockedTargetID == 1 && f2.lockedTargetID == 1 && f3.lockedTargetID == 2,
          "Switch hysteresis holds Target 1 across 1.0 deg crossover, switches cleanly at 5.0 deg")
}

// 10. Without prior lock, controller prefers closer angular target
do {
    let ctrl = AimAssistController()
    let res = ctrl.evaluate(
        origin: origin,
        aimForward: forward,
        lookInput: .zero,
        dt: 1.0 / 60.0,
        targets: [
            targetAt(angleDeg: 7.5, distance: 15.0, id: 10),
            targetAt(angleDeg: -2.5, distance: 28.0, id: 20),
            targetAt(angleDeg: 5.0, distance: 20.0, id: 30)
        ]
    )
    check(res.lockedTargetID == 20, "Selects closest angular target (2.5 deg) when unlocked")
}

// 11. Half intensity (0.5) scales slowdown and bullet cone proportionally
do {
    let halfCtrl = AimAssistController(config: AimAssistConfig(intensity: 0.5))
    let tCenter = targetAt(angleDeg: 0.0, distance: 20.0, id: 1)
    let tEdgeBullet = targetAt(angleDeg: 2.0, distance: 20.0, id: 2) // 2.0 > 3.0 * 0.5 = 1.5 deg

    let rCenter = halfCtrl.evaluate(origin: origin, aimForward: forward, lookInput: SIMD2<Double>(1.0, 0.0), dt: 1.0 / 60.0, targets: [tCenter])
    halfCtrl.resetLock()
    let rEdge = halfCtrl.evaluate(origin: origin, aimForward: forward, lookInput: SIMD2<Double>(1.0, 0.0), dt: 1.0 / 60.0, targets: [tEdgeBullet])

    // At 0.5 intensity, slowdown = 1 - (1 - 0.42) * 0.5 = 0.71
    check(approx(rCenter.slowdownMultiplier, 0.71, eps: 1e-4) && !rEdge.bulletMagnetized,
          String(format: "Half intensity (0.5) gives slowdown=%.2f and shrinks bullet cone to 1.5 deg", rCenter.slowdownMultiplier))
}

// 12. Determinism and throughput benchmark
do {
    let targets = [
        targetAt(angleDeg: 2.2, distance: 18.0, id: 1, elevDeg: 0.8),
        targetAt(angleDeg: -5.5, distance: 24.0, id: 2, elevDeg: -1.2),
        targetAt(angleDeg: 9.0, distance: 32.0, id: 3, elevDeg: 0.0),
        targetAt(angleDeg: 1.0, distance: 62.0, id: 4, elevDeg: 0.0)
    ]

    func runReplay() -> [AimAssistResult] {
        let ctrl = AimAssistController()
        var out: [AimAssistResult] = []
        for i in 0..<30 {
            let yaw = sin(Double(i) * 0.25) * 0.12
            let fwd = simd_normalize(SIMD3<Double>(sin(yaw), 0.0, cos(yaw)))
            let res = ctrl.evaluate(
                origin: origin,
                aimForward: fwd,
                lookInput: SIMD2<Double>(0.3, -0.1),
                dt: 1.0 / 60.0,
                targets: targets
            )
            out.append(res)
        }
        return out
    }

    let r1 = runReplay()
    let r2 = runReplay()

    let benchCtrl = AimAssistController()
    let iters = 100_000
    let t0 = Date().timeIntervalSinceReferenceDate
    var sink = 0.0
    for i in 0..<iters {
        let ang = Double(i & 15) * 0.01 - 0.08
        let fwd = SIMD3<Double>(sin(ang), 0.0, cos(ang))
        let res = benchCtrl.evaluate(
            origin: origin,
            aimForward: fwd,
            lookInput: SIMD2<Double>(0.5, 0.0),
            dt: 1.0 / 60.0,
            targets: targets
        )
        sink += res.slowdownMultiplier + res.rotationalPullDeltaDeg.x
    }
    let elapsed = max(1e-6, Date().timeIntervalSinceReferenceDate - t0)
    let evalsPerSec = Double(iters) / elapsed
    print(String(format: "[BENCH] aim-assist (4 targets): %.2fM evals/s (%.3f ms for %d evals, sink=%.2f)",
                 evalsPerSec / 1e6, elapsed * 1000.0, iters, sink))

    check(r1 == r2 && evalsPerSec > 50_000,
          "Deterministic aim-assist replay matches bit-for-bit")
}

print("Summary: \(passedChecks) passed, \(failedChecks) failed")
if failedChecks > 0 {
    exit(1)
}
print("all checks PASS")
