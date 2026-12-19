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

func makeCapeChain(
    root: SIMD3<Float> = SIMD3<Float>(0, 1.5, 0),
    stiffness: Float = 16.0,
    damping: Float = 3.8,
    wind: SIMD3<Float> = .zero,
    colliders: [SphereCollider] = []
) -> SpringBoneChain {
    let segs: [Float] = [0.18, 0.18, 0.18, 0.18, 0.18, 0.18] // 6 segments, 1.08 m total
    let cfg = SpringBoneConfig(
        stiffness: stiffness,
        damping: damping,
        gravity: SIMD3<Float>(0, -9.81, 0),
        wind: wind,
        nodeRadius: 0.015,
        maxSubstepDt: 1.0 / 120.0,
        constraintIterations: 8
    )
    return SpringBoneChain(
        rootPosition: root,
        segmentLengths: segs,
        localRestDirection: SIMD3<Float>(-0.18, -0.98, 0.0),
        config: cfg,
        colliders: colliders
    )
}

func dumpVisualData() {
    // Panel 1: Sprint (+X at 5.0 m/s for 0.45 s) then sudden stop, capturing 4 timestamps
    let dt: Float = 1.0 / 120.0
    var sprintChain = makeCapeChain(root: SIMD3<Float>(0.0, 1.45, 0.0), stiffness: 14.0, damping: 2.8)
    let captureSteps = [0, 48, 84, 240] // t = 0.00s (rest), 0.40s (sprint lag), 0.70s (stop overshoot), 2.00s (settled)
    let captureLabels = ["t=0.00s (Rest)", "t=0.40s (Sprint lag)", "t=0.70s (Stop swing)", "t=2.00s (Settled)"]

    var sprintSnaps: [[String: Any]] = []
    var rootX: Float = 0.0
    var rootTrail: [[Float]] = []

    for step in 0...240 {
        if step > 0 {
            let t = Float(step) * dt
            // Sprint from t=0..0.45s at 4.8 m/s, then abrupt stop at x = 2.16 m
            if t <= 0.45 {
                rootX += 4.8 * dt
            }
            sprintChain.step(rootPosition: SIMD3<Float>(rootX, 1.45, 0.0), dt: dt)
        }
        if step % 6 == 0 {
            rootTrail.append([rootX, 1.45])
        }
        if let idx = captureSteps.firstIndex(of: step) {
            sprintSnaps.append([
                "label": captureLabels[idx],
                "t": Double(Float(step) * dt),
                "nodes": sprintChain.positions.map { [$0.x, $0.y] },
            ])
        }
    }

    // Panel 2: Cape hanging against a torso sphere collider under mild forward wind (+X),
    // comparing WITHOUT collision vs WITH sphere collision constraint.
    let torsoSphere = SphereCollider(center: SIMD3<Float>(0.18, 0.92, 0.0), radius: 0.30)
    let root2 = SIMD3<Float>(0.0, 1.45, 0.0)
    let wind2 = SIMD3<Float>(10.5, 0.0, 0.0)

    var noColChain = makeCapeChain(root: root2, stiffness: 10.0, damping: 4.5, wind: wind2, colliders: [])
    var withColChain = makeCapeChain(root: root2, stiffness: 10.0, damping: 4.5, wind: wind2, colliders: [torsoSphere])

    for _ in 0..<180 {
        noColChain.step(rootPosition: root2, dt: dt)
        withColChain.step(rootPosition: root2, dt: dt)
    }

    let payload: [String: Any] = [
        "sprintSnaps": sprintSnaps,
        "rootTrail": rootTrail,
        "sphere": ["cx": torsoSphere.center.x, "cy": torsoSphere.center.y, "r": torsoSphere.radius],
        "noCollisionNodes": noColChain.positions.map { [$0.x, $0.y] },
        "withCollisionNodes": withColChain.positions.map { [$0.x, $0.y] },
    ]
    let data = try! JSONSerialization.data(withJSONObject: payload, options: [])
    print(String(data: data, encoding: .utf8)!)
}

func runTests() {
    print("Secondary Motion Spring Bones Tests")
    let dt: Float = 1.0 / 120.0

    // 1. Stationary chain hangs smoothly along gravity/rest equilibrium with near-zero velocity
    var statChain = makeCapeChain(root: SIMD3<Float>(0, 1.5, 0), stiffness: 12.0, damping: 4.5)
    for _ in 0..<360 { // 3.0 s
        statChain.step(rootPosition: SIMD3<Float>(0, 1.5, 0), dt: dt)
    }
    let settledSpeed = statChain.meanNodeSpeed(referenceDt: dt)
    let tipBelowRoot = statChain.tipPosition.y < 0.45 && abs(statChain.tipPosition.z) < 1e-5
    check(
        settledSpeed < 1e-3 && tipBelowRoot,
        String(format: "stationary chain settles at gravity/rest equilibrium (speed=%.2e m/s, tipY=%.3f m)", settledSpeed, statChain.tipPosition.y)
    )

    // 2. Sudden root acceleration (+6 m/s sprint along +X) creates trailing lag behind root
    var sprintChain = makeCapeChain(root: SIMD3<Float>(0, 1.5, 0), stiffness: 14.0, damping: 3.0)
    var rx: Float = 0.0
    for _ in 0..<60 { // 0.5 s sprint
        rx += 6.0 * dt
        sprintChain.step(rootPosition: SIMD3<Float>(rx, 1.5, 0), dt: dt)
    }
    let sprintLag = rx - sprintChain.tipPosition.x
    check(
        sprintLag > 0.45,
        String(format: "sprint acceleration creates trailing lag behind root (lag=%.3f m)", sprintLag)
    )

    // 3. Sudden stop causes damped forward overshoot swing and settles smoothly without exploding
    var maxForwardX = sprintChain.tipPosition.x
    for _ in 0..<480 { // 4.0 s after stop
        sprintChain.step(rootPosition: SIMD3<Float>(rx, 1.5, 0), dt: dt)
        maxForwardX = max(maxForwardX, sprintChain.tipPosition.x)
    }
    let overshootPastRoot = maxForwardX - rx
    let postStopSpeed = sprintChain.meanNodeSpeed(referenceDt: dt)
    let allFinite = sprintChain.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
    check(
        overshootPastRoot > 0.15 && postStopSpeed < 1e-2 && allFinite,
        String(format: "sudden stop swings forward (+%.3f m past root) and settles cleanly (v=%.2e m/s)", overshootPastRoot, postStopSpeed)
    )

    // 4. Segment lengths remain exact within 1e-4 under violent sprint, stop, wind, and sphere collision
    let sphere = SphereCollider(center: SIMD3<Float>(0.18, 0.92, 0.0), radius: 0.30)
    var stressChain = makeCapeChain(
        root: SIMD3<Float>(0, 1.5, 0),
        stiffness: 14.0,
        damping: 3.0,
        wind: SIMD3<Float>(9.0, 0.0, 4.0),
        colliders: [sphere]
    )
    var worstLenErr: Float = 0.0
    var minSphereClearance: Float = Float.greatestFiniteMagnitude
    for step in 0..<240 {
        let t = Float(step) * dt
        let rPos = SIMD3<Float>(t < 0.6 ? sin(t * 8.0) * 0.12 : 0.0, 1.5, 0.0)
        stressChain.step(rootPosition: rPos, dt: dt)
        worstLenErr = max(worstLenErr, stressChain.maxLengthError())
        for i in 1..<stressChain.nodeCount {
            let clearance = simd_length(stressChain.positions[i] - sphere.center) - sphere.radius
            minSphereClearance = min(minSphereClearance, clearance)
        }
    }
    check(worstLenErr < 1e-4, String(format: "bone segment lengths remain exact under stress (maxErr=%.2e m)", worstLenErr))

    // 5. Higher stiffness pulls chain closer to rest pose than low stiffness under equal wind/gravity
    let windLoad = SIMD3<Float>(10.0, 0.0, 0.0)
    var softChain = makeCapeChain(root: SIMD3<Float>(0, 1.5, 0), stiffness: 4.0, damping: 5.0, wind: windLoad)
    var stiffChain = makeCapeChain(root: SIMD3<Float>(0, 1.5, 0), stiffness: 60.0, damping: 5.0, wind: windLoad)
    let restTip = softChain.tipPosition
    for _ in 0..<240 {
        softChain.step(rootPosition: SIMD3<Float>(0, 1.5, 0), dt: dt)
        stiffChain.step(rootPosition: SIMD3<Float>(0, 1.5, 0), dt: dt)
    }
    let softDisp = simd_length(softChain.tipPosition - restTip)
    let stiffDisp = simd_length(stiffChain.tipPosition - restTip)
    check(
        stiffDisp < softDisp * 0.5,
        String(format: "higher stiffness stays closer to rest (stiffDisp=%.3f m < softDisp=%.3f m)", stiffDisp, softDisp)
    )

    // 6. Sphere collider keeps every chain node strictly outside radius r across all frames
    check(
        minSphereClearance >= 0.0,
        String(format: "sphere collider pushes every node outside radius r (minClearance=+%.4f m)", minSphereClearance)
    )

    // 7. Wind vector deflects tail cleanly in the +Z wind direction
    var windChain = makeCapeChain(root: SIMD3<Float>(0, 1.5, 0), stiffness: 10.0, damping: 4.5, wind: SIMD3<Float>(0, 0, 12.0))
    for _ in 0..<240 {
        windChain.step(rootPosition: SIMD3<Float>(0, 1.5, 0), dt: dt)
    }
    check(
        windChain.tipPosition.z > 0.35,
        String(format: "wind vector deflects tail along +Z (tipZ=+%.3f m)", windChain.tipPosition.z)
    )

    // 8. Large dt (1/15 s frame hitch) sub-stepping remains stable and tracks fine 1/120 s stepping
    var fineChain = makeCapeChain(root: SIMD3<Float>(0, 1.5, 0), stiffness: 16.0, damping: 4.0, wind: SIMD3<Float>(6.0, 0, 2.0))
    var coarseChain = makeCapeChain(root: SIMD3<Float>(0, 1.5, 0), stiffness: 16.0, damping: 4.0, wind: SIMD3<Float>(6.0, 0, 2.0))
    for i in 1...120 { // 1.0 s at 120 Hz
        let t = Float(i) * (1.0 / 120.0)
        fineChain.step(rootPosition: SIMD3<Float>(t * 2.0, 1.5, 0), dt: 1.0 / 120.0)
    }
    for i in 1...15 { // 1.0 s at 15 Hz (66.7 ms hitches)
        let t = Float(i) * (1.0 / 15.0)
        coarseChain.step(rootPosition: SIMD3<Float>(t * 2.0, 1.5, 0), dt: 1.0 / 15.0)
    }
    let dtDiff = simd_length(fineChain.tipPosition - coarseChain.tipPosition)
    check(
        dtDiff < 1e-3 && coarseChain.maxLengthError() < 1e-4,
        String(format: "large dt (66.7 ms) sub-stepping matches 120 Hz closely (tipDiff=%.2e m)", dtDiff)
    )

    // 9. Higher damping reduces stop-overshoot compared to low damping
    var lowDamp = makeCapeChain(root: SIMD3<Float>(0, 1.5, 0), stiffness: 14.0, damping: 1.2)
    var highDamp = makeCapeChain(root: SIMD3<Float>(0, 1.5, 0), stiffness: 14.0, damping: 8.0)
    var xRun: Float = 0.0
    for _ in 0..<48 {
        xRun += 5.0 * dt
        lowDamp.step(rootPosition: SIMD3<Float>(xRun, 1.5, 0), dt: dt)
        highDamp.step(rootPosition: SIMD3<Float>(xRun, 1.5, 0), dt: dt)
    }
    var lowPeak: Float = -1e9
    var highPeak: Float = -1e9
    for _ in 0..<120 {
        lowDamp.step(rootPosition: SIMD3<Float>(xRun, 1.5, 0), dt: dt)
        highDamp.step(rootPosition: SIMD3<Float>(xRun, 1.5, 0), dt: dt)
        lowPeak = max(lowPeak, lowDamp.tipPosition.x - xRun)
        highPeak = max(highPeak, highDamp.tipPosition.x - xRun)
    }
    check(
        highPeak < lowPeak - 0.15,
        String(format: "higher damping reduces forward overshoot (high=%.3f m < low=%.3f m)", highPeak, lowPeak)
    )

    // 10. Animated root rotation rotates the rest-pose target smoothly
    var rotChain = makeCapeChain(root: SIMD3<Float>(0, 1.5, 0), stiffness: 45.0, damping: 6.0)
    rotChain.config.gravity = .zero
    let rot90 = simd_quatf(angle: Float.pi * 0.5, axis: SIMD3<Float>(0, 0, 1))
    for _ in 0..<180 {
        rotChain.step(rootPosition: SIMD3<Float>(0, 1.5, 0), rootRotation: rot90, dt: dt)
    }
    // Rotating (0, -1, 0) by +90 deg around Z points toward (+1, 0, 0)
    check(
        rotChain.tipPosition.x > 0.85,
        String(format: "root rotation steers stiffness rest target (tipX=+%.3f m)", rotChain.tipPosition.x)
    )

    // 11. Throughput benchmark: 10-bone chain with 2 sphere colliders x 20,000 steps
    let colliders2 = [
        SphereCollider(center: SIMD3<Float>(0.16, 1.05, 0.0), radius: 0.24),
        SphereCollider(center: SIMD3<Float>(0.12, 0.65, 0.0), radius: 0.22),
    ]
    var benchChain = SpringBoneChain(
        rootPosition: SIMD3<Float>(0, 1.5, 0),
        segmentLengths: [Float](repeating: 0.12, count: 10),
        config: SpringBoneConfig(stiffness: 18.0, damping: 4.0, wind: SIMD3<Float>(5, 0, 1), constraintIterations: 4),
        colliders: colliders2
    )
    let benchSteps = 20_000
    let t0 = DispatchTime.now().uptimeNanoseconds
    var sink: Float = 0.0
    for s in 0..<benchSteps {
        let ang = Float(s) * 0.01
        let rp = SIMD3<Float>(0.1 * sin(ang), 1.5, 0.05 * cos(ang))
        benchChain.step(rootPosition: rp, dt: 1.0 / 120.0)
        sink += benchChain.tipPosition.x
    }
    let ns = DispatchTime.now().uptimeNanoseconds - t0
    let usPerStep = Double(ns) / 1e3 / Double(benchSteps)
    check(
        sink.isFinite && usPerStep > 0.0,
        String(format: "benchmark 10-bone + 2 colliders: %.3f us/step (20k steps)", usPerStep)
    )

    // 12. Determinism: identical simulations produce bit-identical node positions
    func runDeterministic() -> [SIMD3<Float>] {
        var c = makeCapeChain(root: SIMD3<Float>(0, 1.5, 0), stiffness: 15.0, damping: 3.5, wind: SIMD3<Float>(4, 0, 2), colliders: [sphere])
        for s in 1...120 {
            let t = Float(s) * dt
            c.step(rootPosition: SIMD3<Float>(0.2 * sin(t * 5.0), 1.5, 0), dt: dt)
        }
        return c.positions
    }
    let pA = runDeterministic()
    let pB = runDeterministic()
    var bitSame = (pA.count == pB.count)
    for i in 0..<pA.count where bitSame {
        if pA[i].x.bitPattern != pB[i].x.bitPattern ||
           pA[i].y.bitPattern != pB[i].y.bitPattern ||
           pA[i].z.bitPattern != pB[i].z.bitPattern {
            bitSame = false
        }
    }
    check(bitSame, "determinism: repeated spring-bone runs are bit-identical")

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
