import Foundation
import simd

var failures = 0
var checksRun = 0

func check(_ condition: Bool, _ label: String) {
    checksRun += 1
    if condition {
        print("  PASS: \(label)")
    } else {
        failures += 1
        print("  FAIL: \(label)")
    }
}

func isFiniteVec(_ v: SIMD3<Float>) -> Bool {
    v.x.isFinite && v.y.isFinite && v.z.isFinite
}

func dumpVisualData() {
    // Panel 1: 2-bone leg IK planting foot on a sloped ramp + one unreachable far target.
    // Side view uses (x, y) plane; hip moves horizontally over a ramp y = 0.28 * (x + 0.35).
    let l1: Float = 0.55
    let l2: Float = 0.52
    let poleOffset = SIMD3<Float>(0.65, -0.10, 0.0) // knee bends forward (+X)

    struct LegCase {
        let label: String
        let hip: SIMD3<Float>
        let target: SIMD3<Float>
    }
    let cases = [
        LegCase(label: "Level step",   hip: SIMD3<Float>(-0.20, 1.00, 0), target: SIMD3<Float>(-0.12, 0.05, 0)),
        LegCase(label: "Slope crouch", hip: SIMD3<Float>(0.62,  1.00, 0), target: SIMD3<Float>(0.72,  0.34, 0)),
        LegCase(label: "Over-reach",   hip: SIMD3<Float>(1.45,  1.25, 0), target: SIMD3<Float>(2.05,  0.10, 0)),
    ]

    var legOut: [[String: Any]] = []
    for c in cases {
        let pole = c.hip + poleOffset
        let res = TwoBoneIK.solve(root: c.hip, upperLength: l1, lowerLength: l2, target: c.target, poleTarget: pole)
        legOut.append([
            "label": c.label,
            "root": [res.root.x, res.root.y],
            "mid": [res.mid.x, res.mid.y],
            "end": [res.end.x, res.end.y],
            "target": [c.target.x, c.target.y],
            "pole": [pole.x, pole.y],
            "reached": res.reached,
            "angleDeg": Double(res.interiorAngleRad * 180.0 / Float.pi)
        ])
    }

    // Panel 2: 5-bone (6-joint) FABRIK chain converging across iterations 0, 1, 3, 8
    let initialChain: [SIMD3<Float>] = [
        SIMD3<Float>(0.0, 0.0, 0.0),
        SIMD3<Float>(0.0, 0.45, 0.0),
        SIMD3<Float>(0.0, 0.90, 0.0),
        SIMD3<Float>(0.0, 1.32, 0.0),
        SIMD3<Float>(0.0, 1.72, 0.0),
        SIMD3<Float>(0.0, 2.08, 0.0),
    ]
    let fabrikTarget = SIMD3<Float>(1.65, 1.02, 0.0)
    let fabRes = FABRIKSolver.solve(
        joints: initialChain,
        target: fabrikTarget,
        tolerance: 1e-4,
        maxIterations: 12,
        recordHistory: true
    )

    let lastIdx = fabRes.history.count - 1
    let snapIters = [0, min(1, lastIdx), min(3, lastIdx), min(8, lastIdx)]
    var fabSnaps: [[String: Any]] = []
    for k in snapIters {
        let pts = fabRes.history[k].map { [$0.x, $0.y] }
        fabSnaps.append([
            "iter": k,
            "error": Double(fabRes.errorHistory[k]),
            "joints": pts
        ])
    }

    let payload: [String: Any] = [
        "legs": legOut,
        "fabrikTarget": [fabrikTarget.x, fabrikTarget.y],
        "fabrikSnaps": fabSnaps,
        "fabrikErrors": fabRes.errorHistory.map { Double($0) }
    ]
    let data = try! JSONSerialization.data(withJSONObject: payload, options: [])
    print(String(data: data, encoding: .utf8)!)
}

func runTests() {
    print("Inverse Kinematics (2-Bone Analytic & FABRIK) Tests")
    let root = SIMD3<Float>(0.0, 1.0, 0.0)
    let l1: Float = 0.60
    let l2: Float = 0.50

    // 1. 2-bone reachable target lands end-effector within 1e-4
    let target1 = SIMD3<Float>(0.25, 0.15, 0.10)
    let pole1 = SIMD3<Float>(0.0, 0.5, 1.0)
    let r1 = TwoBoneIK.solve(root: root, upperLength: l1, lowerLength: l2, target: target1, poleTarget: pole1)
    let endErr1 = simd_length(r1.end - target1)
    check(r1.reached && endErr1 < 1e-4, String(format: "2-bone reachable target hits end-effector (err=%.2e)", endErr1))

    // 2. 2-bone preserves exact bone lengths L1 and L2 within 1e-5 across multiple targets
    let testTargets = [
        SIMD3<Float>(0.25, 0.15, 0.10),
        SIMD3<Float>(-0.30, 0.45, -0.20),
        SIMD3<Float>(0.05, 0.80, 0.05),
        SIMD3<Float>(0.70, 0.60, 0.25),
    ]
    var maxLenErr2B: Float = 0.0
    for tgt in testTargets {
        let r = TwoBoneIK.solve(root: root, upperLength: l1, lowerLength: l2, target: tgt, poleTarget: pole1)
        maxLenErr2B = max(maxLenErr2B, abs(simd_length(r.mid - r.root) - l1))
        maxLenErr2B = max(maxLenErr2B, abs(simd_length(r.end - r.mid) - l2))
    }
    check(maxLenErr2B < 1e-5, String(format: "2-bone preserves L1 & L2 across targets (maxErr=%.2e)", maxLenErr2B))

    // 3. Pole vector bends knee strictly toward pole hemisphere (+Z, -Z, +X)
    let poles = [
        SIMD3<Float>(0.0, 0.5,  1.0),
        SIMD3<Float>(0.0, 0.5, -1.0),
        SIMD3<Float>(1.0, 0.5,  0.0),
    ]
    let verticalTarget = SIMD3<Float>(0.0, 0.2, 0.0)
    var poleAligned = true
    var minPoleDot: Float = 1.0
    for p in poles {
        let r = TwoBoneIK.solve(root: root, upperLength: l1, lowerLength: l2, target: verticalTarget, poleTarget: p)
        let axis = simd_normalize(verticalTarget - root)
        let midRel = r.mid - root
        let midPerp = simd_normalize(midRel - axis * simd_dot(midRel, axis))
        let poleRel = p - root
        let polePerp = simd_normalize(poleRel - axis * simd_dot(poleRel, axis))
        let d = simd_dot(midPerp, polePerp)
        minPoleDot = min(minPoleDot, d)
        if d < 0.999 { poleAligned = false }
    }
    check(poleAligned, String(format: "2-bone bends strictly into pole hemisphere (minDot=%.6f)", minPoleDot))

    // 4. Unreachable far target stretches cleanly along target ray at 0.999 * (L1 + L2) with zero NaN
    let farTarget = SIMD3<Float>(2.5, 1.0, 0.0)
    let rFar = TwoBoneIK.solve(root: root, upperLength: l1, lowerLength: l2, target: farTarget, poleTarget: pole1)
    let expectedFarDist = 0.999 * (l1 + l2)
    let farDistErr = abs(simd_length(rFar.end - root) - expectedFarDist)
    let farRayDot = simd_dot(simd_normalize(rFar.end - root), simd_normalize(farTarget - root))
    let farLenErr = max(abs(simd_length(rFar.mid - root) - l1), abs(simd_length(rFar.end - rFar.mid) - l2))
    check(
        !rFar.reached && isFiniteVec(rFar.mid) && isFiniteVec(rFar.end) && farDistErr < 1e-5 && farRayDot > 0.99999 && farLenErr < 1e-5,
        String(format: "2-bone far target clamps cleanly at 0.999*(L1+L2) (distErr=%.2e, lenErr=%.2e)", farDistErr, farLenErr)
    )

    // 5. Too-close target inside |L1 - L2| and exact zero-distance stay valid with zero NaN
    let closeTarget = root + SIMD3<Float>(0.02, -0.02, 0.0) // dist ~ 0.028 < |0.6 - 0.5| = 0.1
    let rClose = TwoBoneIK.solve(root: root, upperLength: l1, lowerLength: l2, target: closeTarget, poleTarget: pole1)
    let rZero = TwoBoneIK.solve(root: root, upperLength: l1, lowerLength: l2, target: root, poleTarget: pole1)
    let closeLenErr = max(
        max(abs(simd_length(rClose.mid - root) - l1), abs(simd_length(rClose.end - rClose.mid) - l2)),
        max(abs(simd_length(rZero.mid - root) - l1), abs(simd_length(rZero.end - rZero.mid) - l2))
    )
    check(
        isFiniteVec(rClose.mid) && isFiniteVec(rZero.mid) && closeLenErr < 1e-5,
        String(format: "2-bone inner/zero targets avoid NaN and preserve lengths (lenErr=%.2e)", closeLenErr)
    )

    // 6. Colinear pole vector (pole lying directly on root->target line) falls back cleanly without NaN
    let colinearPole = root + (verticalTarget - root) * 0.5
    let rCol = TwoBoneIK.solve(root: root, upperLength: l1, lowerLength: l2, target: verticalTarget, poleTarget: colinearPole)
    let colErr = max(
        simd_length(rCol.end - verticalTarget),
        max(abs(simd_length(rCol.mid - root) - l1), abs(simd_length(rCol.end - rCol.mid) - l2))
    )
    check(isFiniteVec(rCol.mid) && colErr < 1e-5, String(format: "2-bone colinear pole fallback valid (err=%.2e)", colErr))

    // 7. FABRIK 5-joint (4-segment) chain reaches target within 1e-3 in <= 10 iterations
    let chain5: [SIMD3<Float>] = [
        SIMD3<Float>(0.0, 0.0, 0.0),
        SIMD3<Float>(0.0, 0.5, 0.0),
        SIMD3<Float>(0.0, 1.0, 0.0),
        SIMD3<Float>(0.0, 1.45, 0.0),
        SIMD3<Float>(0.0, 1.85, 0.0),
    ]
    let fabTarget = SIMD3<Float>(1.15, 0.65, 0.35)
    let fab1 = FABRIKSolver.solve(joints: chain5, target: fabTarget, tolerance: 1e-3, maxIterations: 15, recordHistory: true)
    check(
        fab1.converged && fab1.iterations <= 10 && fab1.endError < 1e-3,
        String(format: "FABRIK 5-joint reaches target in %d iters (err=%.2e)", fab1.iterations, fab1.endError)
    )

    // 8. FABRIK preserves every segment length within 1e-4
    var maxFabLenErr: Float = 0.0
    for i in 0..<(chain5.count - 1) {
        let origL = simd_length(chain5[i + 1] - chain5[i])
        let solvedL = simd_length(fab1.joints[i + 1] - fab1.joints[i])
        maxFabLenErr = max(maxFabLenErr, abs(solvedL - origL))
    }
    check(maxFabLenErr < 1e-4, String(format: "FABRIK preserves all segment lengths (maxErr=%.2e)", maxFabLenErr))

    // 9. FABRIK keeps root strictly pinned at origin
    let rootDrift = simd_length(fab1.joints[0] - chain5[0])
    check(rootDrift < 1e-6, String(format: "FABRIK keeps root pinned at origin (drift=%.2e)", rootDrift))

    // 10. FABRIK unreachable target converges to straight line toward target with exact lengths
    let farFabTarget = SIMD3<Float>(3.5, 1.2, -0.8)
    let fabFar = FABRIKSolver.solve(joints: chain5, target: farFabTarget, tolerance: 1e-3, maxIterations: 15)
    let rayDir = simd_normalize(farFabTarget - chain5[0])
    var maxAlignErr: Float = 0.0
    var maxFarLenErr: Float = 0.0
    for i in 0..<(chain5.count - 1) {
        let seg = fabFar.joints[i + 1] - fabFar.joints[i]
        let origL = simd_length(chain5[i + 1] - chain5[i])
        maxFarLenErr = max(maxFarLenErr, abs(simd_length(seg) - origL))
        maxAlignErr = max(maxAlignErr, 1.0 - simd_dot(simd_normalize(seg), rayDir))
    }
    check(
        !fabFar.converged && maxAlignErr < 1e-5 && maxFarLenErr < 1e-4,
        String(format: "FABRIK unreachable target stretches straight along ray (alignErr=%.2e, lenErr=%.2e)", maxAlignErr, maxFarLenErr)
    )

    // 11. FABRIK monotonic error reduction + throughput benchmark (2-bone & FABRIK)
    var monotonic = true
    for i in 0..<(fab1.errorHistory.count - 1) {
        if fab1.errorHistory[i + 1] > fab1.errorHistory[i] + 1e-5 {
            monotonic = false
        }
    }
    let benchCount = 50_000
    let t0 = DispatchTime.now().uptimeNanoseconds
    var acc2B: Float = 0.0
    for i in 0..<benchCount {
        let a = Float(i) * 0.001
        let tgt = SIMD3<Float>(0.3 * cos(a), 0.35 + 0.25 * sin(a), 0.15 * sin(a * 0.7))
        let res = TwoBoneIK.solve(root: root, upperLength: l1, lowerLength: l2, target: tgt, poleTarget: pole1)
        acc2B += res.mid.x
    }
    let t1 = DispatchTime.now().uptimeNanoseconds
    var accFab: Float = 0.0
    for i in 0..<benchCount {
        let a = Float(i) * 0.001
        let tgt = SIMD3<Float>(0.9 + 0.3 * cos(a), 0.7 + 0.3 * sin(a), 0.2 * sin(a))
        let res = FABRIKSolver.solve(joints: chain5, target: tgt, tolerance: 1e-3, maxIterations: 10)
        accFab += res.joints[4].x
    }
    let t2 = DispatchTime.now().uptimeNanoseconds
    let us2B = Double(t1 - t0) / 1e3 / Double(benchCount)
    let usFab = Double(t2 - t1) / 1e3 / Double(benchCount)
    check(
        monotonic && acc2B.isFinite && accFab.isFinite,
        String(format: "monotonic FABRIK convergence & throughput (2-bone=%.3f us/solve, FABRIK=%.3f us/solve)", us2B, usFab)
    )

    // 12. Determinism: repeated 2-bone & FABRIK solves are bit-identical
    let fab2 = FABRIKSolver.solve(joints: chain5, target: fabTarget, tolerance: 1e-3, maxIterations: 15)
    let r1Repeat = TwoBoneIK.solve(root: root, upperLength: l1, lowerLength: l2, target: target1, poleTarget: pole1)
    var identical = (r1.mid.x.bitPattern == r1Repeat.mid.x.bitPattern && r1.end.y.bitPattern == r1Repeat.end.y.bitPattern)
    for i in 0..<chain5.count where identical {
        if fab1.joints[i].x.bitPattern != fab2.joints[i].x.bitPattern ||
           fab1.joints[i].y.bitPattern != fab2.joints[i].y.bitPattern ||
           fab1.joints[i].z.bitPattern != fab2.joints[i].z.bitPattern {
            identical = false
        }
    }
    check(identical, "determinism: 2-bone & FABRIK solves are bit-identical")

    print("Summary: \(checksRun - failures)/\(checksRun) checks passed")
    if failures > 0 {
        exit(1)
    }
    print("all checks PASS")
}

if CommandLine.arguments.contains("--dump") {
    dumpVisualData()
} else {
    runTests()
}
