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

func dumpVisualData() {
    let dt: Float = 1.0 / 120.0
    var cfg = RagdollConfig()
    cfg.solverIterations = 12
    cfg.restitution = 0.22
    cfg.friction = 0.65
    var world = RagdollWorld.makeStickFigure(standingAt: SIMD3<Float>(0, 0, 0), config: cfg)

    // Apply horizontal hit impulse to head + slight chest knockback at t = 0
    world.applyImpulse(index: 0, deltaVelocity: SIMD3<Float>(7.2, 0.8, 0.0), dt: dt)
    world.applyImpulse(index: 1, deltaVelocity: SIMD3<Float>(2.4, 0.2, 0.0), dt: dt)

    let targetTimes: [Float] = [0.0, 0.15, 0.35, 0.60, 1.00]
    let targetSteps = targetTimes.map { Int(round($0 / dt)) }
    let maxStep = targetSteps.last ?? 120

    var snapshots: [[String: Any]] = []
    var headTrail: [[Float]] = []

    for step in 0...maxStep {
        if step % 2 == 0 {
            headTrail.append([world.particles[0].position.x, world.particles[0].position.y])
        }
        if let idx = targetSteps.firstIndex(of: step) {
            let pts: [[String: Any]] = world.particles.map { p in
                [
                    "name": p.name,
                    "x": p.position.x,
                    "y": p.position.y,
                    "r": p.radius,
                ]
            }
            snapshots.append([
                "t": targetTimes[idx],
                "ke": world.kineticEnergy(dt: dt),
                "maxBoneErrPct": world.maxBoneLengthErrorPercent(),
                "particles": pts,
                "trail": headTrail,
            ])
        }
        if step < maxStep {
            world.step(dt: dt)
        }
    }

    let edges: [[Int]] = world.distanceConstraints.map { [$0.a, $0.b] }
    let payload: [String: Any] = [
        "edges": edges,
        "snapshots": snapshots,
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
let dt: Float = 1.0 / 120.0

// 1. Free-fall single particle matches y(t) = y0 - 0.5 * g * t^2 closely
var freeCfg = RagdollConfig(gravity: SIMD3<Float>(0, -9.81, 0), linearDrag: 0.0, solverIterations: 1, floorY: -100.0)
var freeWorld = RagdollWorld(
    particles: [VerletParticle(name: "ball", position: SIMD3<Float>(0, 20, 0), invMass: 1.0, radius: 0.05)],
    config: freeCfg
)
let fallSteps = 60 // 0.5 s
for _ in 0..<fallSteps {
    freeWorld.step(dt: dt)
}
let tFall = Float(fallSteps) * dt
let expectedY = 20.0 - 0.5 * 9.81 * tFall * tFall
let fallErr = abs(freeWorld.particles[0].position.y - expectedY)
check(fallErr < 0.05,
      String(format: "free-fall matches y0 - 0.5*g*t^2 at t=0.5 s (y=%.4f vs %.4f, err=%.4f m)",
             freeWorld.particles[0].position.y, expectedY, fallErr))

// 2. Pinned root stays strictly fixed while hanging bob swings under gravity
var pendWorld = RagdollWorld(
    particles: [
        VerletParticle(name: "root", position: SIMD3<Float>(0, 3, 0), invMass: 0.0, radius: 0.05),
        VerletParticle(name: "bob", position: SIMD3<Float>(1, 3, 0), invMass: 1.0, radius: 0.05),
    ],
    distanceConstraints: [DistanceConstraint(a: 0, b: 1, restLength: 1.0, stiffness: 1.0)],
    pinConstraints: [PinConstraint(index: 0, target: SIMD3<Float>(0, 3, 0))],
    config: RagdollConfig(solverIterations: 10, floorY: 0.0)
)
for _ in 0..<120 {
    pendWorld.step(dt: dt)
}
let rootDrift = simd_length(pendWorld.particles[0].position - SIMD3<Float>(0, 3, 0))
let bobDropped = pendWorld.particles[1].position.y < 2.8
check(rootDrift < 1e-6 && bobDropped,
      String(format: "pinned root stays fixed (drift=%.2e m) while hanging bob swings (y=%.3f m)",
             rootDrift, pendWorld.particles[1].position.y))

// 3. Bone lengths stay within < 0.5% under heavy head impulse with 12 solver iterations
var rag = RagdollWorld.makeStickFigure()
rag.applyImpulse(index: 0, deltaVelocity: SIMD3<Float>(7.5, 0.5, 0.0), dt: dt)
var worstBoneErrPct: Float = 0
var minFloorMargin: Float = 999
for _ in 0..<180 { // 1.5 s
    rag.step(dt: dt)
    worstBoneErrPct = max(worstBoneErrPct, rag.maxBoneLengthErrorPercent())
    for p in rag.particles {
        minFloorMargin = min(minFloorMargin, p.position.y - (rag.config.floorY + p.radius))
    }
}
check(worstBoneErrPct < 0.5,
      String(format: "all 6 bone lengths stay within <0.5%% during impact collapse (worst=%.4f%%)", worstBoneErrPct))

// 4. Floor collision prevents penetration below floorY + radius
check(minFloorMargin >= -1e-4,
      String(format: "floor collision prevents penetration across 180 frames (minMargin=%.2e m)", minFloorMargin))

// 5. Horizontal sliding stops completely via Coulomb surface friction
var slideCfg = RagdollConfig(linearDrag: 0.0, solverIterations: 1, floorY: 0.0, restitution: 0.0, friction: 0.6)
var slideWorld = RagdollWorld(
    particles: [VerletParticle(name: "puck", position: SIMD3<Float>(0, 0.05, 0), invMass: 1.0, radius: 0.05)],
    config: slideCfg
)
slideWorld.applyImpulse(index: 0, deltaVelocity: SIMD3<Float>(4.0, 0.0, 0.0), dt: dt)
for _ in 0..<180 { // 1.5 s (analytic stop time v/(mu*g) = 4/(0.6*9.81) = 0.68 s)
    slideWorld.step(dt: dt)
}
let finalSlideSpeed = simd_length(slideWorld.particles[0].velocity(dt: dt))
let slideDist = slideWorld.particles[0].position.x
check(finalSlideSpeed < 1e-4 && slideDist > 1.0 && slideDist < 1.8,
      String(format: "Coulomb floor friction stops sliding puck (dist=%.3f m, finalSpeed=%.2e m/s)",
             slideDist, finalSlideSpeed))

// 6. Ground restitution bounces dropped particle upward when restitution > 0 vs stays flat at 0
func maxBounceHeight(restitution: Float) -> Float {
    let c = RagdollConfig(linearDrag: 0.0, solverIterations: 1, floorY: 0.0, restitution: restitution, friction: 0.0)
    var w = RagdollWorld(
        particles: [VerletParticle(name: "drop", position: SIMD3<Float>(0, 2.05, 0), invMass: 1.0, radius: 0.05)],
        config: c
    )
    var hitFloor = false
    var reboundMaxY: Float = 0
    for _ in 0..<180 {
        w.step(dt: dt)
        if w.particles[0].position.y <= 0.051 { hitFloor = true }
        if hitFloor {
            reboundMaxY = max(reboundMaxY, w.particles[0].position.y)
        }
    }
    return reboundMaxY
}
let bounceHigh = maxBounceHeight(restitution: 0.6)
let bounceZero = maxBounceHeight(restitution: 0.0)
check(bounceHigh > 0.6 && bounceZero < 0.06,
      String(format: "ground restitution rebounds ball (e=0.6 -> %.2f m vs e=0.0 -> %.2f m)", bounceHigh, bounceZero))

// 7. Bend resistance prevents spine collapse compared to zero-bend ragdoll
func spineMinAngleDeg(withBends: Bool) -> Float {
    var w = RagdollWorld.makeStickFigure()
    if !withBends { w.bendConstraints = [] }
    w.applyImpulse(index: 0, deltaVelocity: SIMD3<Float>(9.0, -3.0, 0.0), dt: dt)
    var minDeg: Float = 180.0
    for _ in 0..<120 {
        w.step(dt: dt)
        let v1 = w.particles[0].position - w.particles[1].position
        let v2 = w.particles[2].position - w.particles[1].position
        let cosA = max(-1.0, min(1.0, simd_dot(v1, v2) / max(simd_length(v1) * simd_length(v2), 1e-6)))
        minDeg = min(minDeg, acos(cosA) * 180.0 / Float.pi)
    }
    return minDeg
}
let minAngleWithBend = spineMinAngleDeg(withBends: true)
let minAngleNoBend = spineMinAngleDeg(withBends: false)
check(minAngleWithBend > minAngleNoBend + 15.0,
      String(format: "bend resistance protects spine angle (with=%.1f deg vs without=%.1f deg)",
             minAngleWithBend, minAngleNoBend))

// 8. Impulse hit to head propagates momentum wave through chest then into pelvis
var propRag = RagdollWorld.makeStickFigure()
propRag.applyImpulse(index: 0, deltaVelocity: SIMD3<Float>(8.0, 0.0, 0.0), dt: dt)
var peakChestVx: Float = 0
var peakPelvisVx: Float = 0
var chestPeakStep = 0
var pelvisPeakStep = 0
for step in 1...48 {
    propRag.step(dt: dt)
    let cvx = propRag.particles[1].velocity(dt: dt).x
    let pvx = propRag.particles[2].velocity(dt: dt).x
    if cvx > peakChestVx { peakChestVx = cvx; chestPeakStep = step }
    if pvx > peakPelvisVx { peakPelvisVx = pvx; pelvisPeakStep = step }
}
check(peakChestVx > 1.5 && peakPelvisVx > 1.0 && chestPeakStep < pelvisPeakStep,
      String(format: "head impulse propagates down spine (chest peak %.2f m/s @ step %d -> pelvis %.2f m/s @ step %d)",
             peakChestVx, chestPeakStep, peakPelvisVx, pelvisPeakStep))

// 9. Higher solver iteration count measurably reduces bone stretch error
func peakStretchError(iterations: Int) -> Float {
    var c = RagdollConfig()
    c.solverIterations = iterations
    var w = RagdollWorld.makeStickFigure(config: c)
    w.applyImpulse(index: 0, deltaVelocity: SIMD3<Float>(10.0, 1.0, 0.0), dt: dt)
    var peak: Float = 0
    for _ in 0..<60 {
        w.step(dt: dt)
        peak = max(peak, w.maxBoneLengthErrorPercent())
    }
    return peak
}
let err2 = peakStretchError(iterations: 2)
let err16 = peakStretchError(iterations: 16)
check(err16 < err2 * 0.2,
      String(format: "more Gauss-Seidel iterations cut stretch error (2 iters=%.3f%% vs 16 iters=%.4f%%)",
             err2, err16))

// 10. Settling kinetic energy decays to near-zero rest on the floor
var settleRag = RagdollWorld.makeStickFigure()
settleRag.applyImpulse(index: 0, deltaVelocity: SIMD3<Float>(6.5, 0.5, 0.0), dt: dt)
let initialKE = settleRag.kineticEnergy(dt: dt)
for _ in 0..<300 { // 2.5 s
    settleRag.step(dt: dt)
}
let settledKE = settleRag.kineticEnergy(dt: dt)
check(initialKE > 80.0 && settledKE < 0.25,
      String(format: "kinetic energy decays to rest (initial=%.1f J -> t=2.5 s: %.4f J)", initialKE, settledKE))

// 11. Center of mass shifts smoothly in +X impulse direction with no NaN
let com = settleRag.centerOfMass()
let noNaN = settleRag.particles.allSatisfy { !$0.position.x.isNaN && !$0.position.y.isNaN && !$0.position.z.isNaN }
check(noNaN && com.x > 0.2 && com.x < 3.5 && com.y > 0.0 && com.y < 0.3,
      String(format: "settled center of mass rests cleanly on floor (CoM x=%.2f m, y=%.2f m)", com.x, com.y))

// 12. Benchmark + determinism across identical ragdoll impact runs
func runRagdollReplay() -> [UInt32] {
    var w = RagdollWorld.makeStickFigure()
    w.applyImpulse(index: 0, deltaVelocity: SIMD3<Float>(7.2, 0.8, 0.0), dt: dt)
    for _ in 0..<180 {
        w.step(dt: dt)
    }
    return w.particles.flatMap { [$0.position.x.bitPattern, $0.position.y.bitPattern, $0.position.z.bitPattern] }
}
let t0 = CFAbsoluteTimeGetCurrent()
var benchWorld = RagdollWorld.makeStickFigure()
benchWorld.applyImpulse(index: 0, deltaVelocity: SIMD3<Float>(7.2, 0.8, 0.0), dt: dt)
let benchSteps = 50_000
for _ in 0..<benchSteps {
    benchWorld.step(dt: dt)
}
let benchElapsed = CFAbsoluteTimeGetCurrent() - t0
let usPerStep = (benchElapsed / Double(benchSteps)) * 1e6
let repA = runRagdollReplay()
let repB = runRagdollReplay()
check(repA == repB,
      String(format: "determinism & perf: bit-identical ragdoll replay (%.2f us/step at 12 iters)", usPerStep))

if failCount > 0 {
    print("FAILED \(failCount) checks")
    exit(1)
}
print("all checks PASS (\(passCount)/\(passCount))")
