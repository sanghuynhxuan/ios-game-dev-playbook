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
    let origin = SIMD3<Float>(0, 1.5, 0)
    let target = SIMD3<Float>(38.0, 5.5, 0)
    let speed: Float = 26.0
    let gravity: Float = 9.81

    guard let pair = solveBallisticArcs(origin: origin, target: target, speed: speed, gravity: gravity) else {
        return
    }

    func sampleAnalytic(_ sol: BallisticSolution, count: Int) -> [[Float]] {
        var pts: [[Float]] = []
        for i in 0...count {
            let t = sol.flightTime * Float(i) / Float(count)
            let p = evalVacuumPosition(origin: origin, velocity: sol.launchVelocity, gravity: gravity, time: t)
            pts.append([p.x, p.y, t])
        }
        return pts
    }

    let lowPts = sampleAnalytic(pair.lowArc, count: 80)
    let highPts = sampleAnalytic(pair.highArc, count: 100)

    let dragCfg = DragProjectileConfig(gravity: gravity, dragCoeff: 0.022)
    let draggedSamples = simulateProjectile(
        origin: origin,
        launchVelocity: pair.lowArc.launchVelocity,
        config: dragCfg,
        dt: 1.0 / 240.0,
        maxTime: 8.0,
        stopAtY: 0.0
    )
    var dragPts: [[Float]] = []
    let strideN = max(1, draggedSamples.count / 90)
    for (idx, s) in draggedSamples.enumerated() where idx % strideN == 0 || idx == draggedSamples.count - 1 {
        dragPts.append([s.position.x, s.position.y, s.time])
    }

    // Moving target lead scenario on XZ plane
    let shooter = SIMD3<Float>(0, 1.0, 0)
    let targetStart = SIMD3<Float>(14.0, 1.0, -14.0)
    let targetVel = SIMD3<Float>(5.5, 0.0, 9.2)
    let leadSpeed: Float = 25.0

    guard let leadSol = solveBallisticLeadIntercept(
        shooterPos: shooter,
        targetPos: targetStart,
        targetVel: targetVel,
        speed: leadSpeed,
        gravity: gravity
    ), let naivePair = solveBallisticArcs(
        origin: shooter,
        target: targetStart,
        speed: leadSpeed,
        gravity: gravity
    ) else {
        return
    }

    let totalT = leadSol.interceptTime
    var targetPath: [[Float]] = []
    var leadPath: [[Float]] = []
    var naivePath: [[Float]] = []
    let steps = 60
    for i in 0...steps {
        let t = totalT * Float(i) / Float(steps)
        let tp = targetStart + targetVel * t
        let lp = evalVacuumPosition(origin: shooter, velocity: leadSol.launchVelocity, gravity: gravity, time: t)
        targetPath.append([tp.x, tp.z, t])
        leadPath.append([lp.x, lp.z, t])
    }
    let naiveT = naivePair.lowArc.flightTime
    for i in 0...steps {
        let t = naiveT * Float(i) / Float(steps)
        let np = evalVacuumPosition(origin: shooter, velocity: naivePair.lowArc.launchVelocity, gravity: gravity, time: t)
        naivePath.append([np.x, np.z, t])
    }
    let targetAtNaiveImpact = targetStart + targetVel * naiveT
    let naiveMissDist = simd_length(targetAtNaiveImpact - targetStart)

    let payload: [String: Any] = [
        "origin": [origin.x, origin.y],
        "target": [target.x, target.y],
        "speed": speed,
        "gravity": gravity,
        "lowArc": [
            "angleDeg": pair.lowArc.launchAngleRad * 180.0 / Float.pi,
            "flightTime": pair.lowArc.flightTime,
            "apexY": pair.lowArc.apexHeight,
            "points": lowPts,
        ],
        "highArc": [
            "angleDeg": pair.highArc.launchAngleRad * 180.0 / Float.pi,
            "flightTime": pair.highArc.flightTime,
            "apexY": pair.highArc.apexHeight,
            "points": highPts,
        ],
        "dragArc": [
            "dragCoeff": dragCfg.dragCoeff,
            "landX": draggedSamples.last?.position.x ?? 0.0,
            "points": dragPts,
        ],
        "leadScenario": [
            "shooter": [shooter.x, shooter.z],
            "targetStart": [targetStart.x, targetStart.z],
            "intercept": [leadSol.interceptPoint.x, leadSol.interceptPoint.z],
            "interceptTime": leadSol.interceptTime,
            "targetAtNaiveImpact": [targetAtNaiveImpact.x, targetAtNaiveImpact.z],
            "naiveImpact": [targetStart.x, targetStart.z],
            "naiveFlightTime": naiveT,
            "naiveMissDist": naiveMissDist,
            "targetPath": targetPath,
            "leadPath": leadPath,
            "naivePath": naivePath,
        ],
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
let g: Float = 9.81
let origin = SIMD3<Float>(0, 0, 0)
let flatTarget = SIMD3<Float>(40, 0, 0)
let speed: Float = 25.0

// 1. Low arc hits stationary flat target at exact computed flight time
let flatPair = solveBallisticArcs(origin: origin, target: flatTarget, speed: speed, gravity: g)
var lowHitErr: Float = 999
if let p = flatPair {
    let landed = evalVacuumPosition(origin: origin, velocity: p.lowArc.launchVelocity, gravity: g, time: p.lowArc.flightTime)
    lowHitErr = simd_length(landed - flatTarget)
}
check(flatPair != nil && lowHitErr < 1e-4,
      String(format: "low arc hits stationary flat target (err=%.2e m, t=%.3f s, angle=%.1f deg)",
             lowHitErr, flatPair?.lowArc.flightTime ?? 0, (flatPair?.lowArc.launchAngleRad ?? 0) * 180 / Float.pi))

// 2. High arc hits same target with strictly longer flight time and higher apex
var highHitErr: Float = 999
var highLonger = false
if let p = flatPair {
    let landed = evalVacuumPosition(origin: origin, velocity: p.highArc.launchVelocity, gravity: g, time: p.highArc.flightTime)
    highHitErr = simd_length(landed - flatTarget)
    highLonger = p.highArc.flightTime > p.lowArc.flightTime && p.highArc.apexHeight > p.lowArc.apexHeight
}
check(highHitErr < 1e-4 && highLonger,
      String(format: "high arc hits same target with longer flight (t=%.3f s, apex=%.2f m)",
             flatPair?.highArc.flightTime ?? 0, flatPair?.highArc.apexHeight ?? 0))

// 3. Out-of-range target returns nil (max range at 25 m/s is v^2/g ~ 63.7 m)
let outOfRange = solveBallisticArcs(origin: origin, target: SIMD3<Float>(72, 0, 0), speed: speed, gravity: g)
check(outOfRange == nil, "out-of-range target (72 m > 63.7 m max) returns nil")

// 4. Elevated target (+12 m above shooter) solved accurately by both arcs
let elevatedTarget = SIMD3<Float>(30, 12, 5)
let elevPair = solveBallisticArcs(origin: origin, target: elevatedTarget, speed: 28.0, gravity: g)
var elevLowErr: Float = 999
var elevHighErr: Float = 999
if let p = elevPair {
    elevLowErr = simd_length(evalVacuumPosition(origin: origin, velocity: p.lowArc.launchVelocity, gravity: g, time: p.lowArc.flightTime) - elevatedTarget)
    elevHighErr = simd_length(evalVacuumPosition(origin: origin, velocity: p.highArc.launchVelocity, gravity: g, time: p.highArc.flightTime) - elevatedTarget)
}
check(elevPair != nil && elevLowErr < 1e-3 && elevHighErr < 1e-3,
      String(format: "elevated target (+12 m) solved accurately (lowErr=%.2e, highErr=%.2e)", elevLowErr, elevHighErr))

// 5. Depressed target (-10 m below shooter) solved accurately
let depressedTarget = SIMD3<Float>(35, -10, -8)
let depPair = solveBallisticArcs(origin: SIMD3<Float>(0, 10, 0), target: depressedTarget, speed: 22.0, gravity: g)
var depErr: Float = 999
if let p = depPair {
    depErr = simd_length(evalVacuumPosition(origin: SIMD3<Float>(0, 10, 0), velocity: p.lowArc.launchVelocity, gravity: g, time: p.lowArc.flightTime) - depressedTarget)
}
check(depPair != nil && depErr < 1e-3,
      String(format: "depressed target (-20 m delta) solved accurately (err=%.2e m)", depErr))

// 6. Linear zero-g lead intercept hits moving target exactly
let linSol = solveLinearLeadIntercept(
    shooterPos: SIMD3<Float>(0, 0, 0),
    targetPos: SIMD3<Float>(20, 0, -10),
    targetVel: SIMD3<Float>(0, 0, 8),
    projectileSpeed: 24.0
)
var linErr: Float = 999
if let s = linSol {
    let projAtT = s.launchVelocity * s.interceptTime
    let tgtAtT = SIMD3<Float>(20, 0, -10) + SIMD3<Float>(0, 0, 8) * s.interceptTime
    linErr = simd_length(projAtT - tgtAtT)
}
check(linSol != nil && linErr < 1e-4,
      String(format: "linear lead solver hits moving target (err=%.2e m, t=%.3f s)", linErr, linSol?.interceptTime ?? 0))

// 7. Ballistic lead solver hits laterally moving target under gravity; naive aim misses
let latTargetPos = SIMD3<Float>(18, 2, -12)
let latTargetVel = SIMD3<Float>(0, 0, 9.5)
let latLead = solveBallisticLeadIntercept(shooterPos: origin, targetPos: latTargetPos, targetVel: latTargetVel, speed: 28.0, gravity: g)
var latErr: Float = 999
var naiveMiss: Float = 0
if let s = latLead, let naive = solveBallisticArcs(origin: origin, target: latTargetPos, speed: 28.0, gravity: g) {
    let landed = evalVacuumPosition(origin: origin, velocity: s.launchVelocity, gravity: g, time: s.interceptTime)
    let tgtNow = latTargetPos + latTargetVel * s.interceptTime
    latErr = simd_length(landed - tgtNow)
    let tgtAtNaiveT = latTargetPos + latTargetVel * naive.lowArc.flightTime
    naiveMiss = simd_length(tgtAtNaiveT - latTargetPos)
}
check(latLead != nil && latErr < 1e-3 && naiveMiss > 5.0,
      String(format: "ballistic lead hits lateral target (err=%.2e m in %d iters) vs naive miss %.2f m",
             latErr, latLead?.iterations ?? 0, naiveMiss))

// 8. Ballistic lead solver hits receding target moving away from shooter
let recPos = SIMD3<Float>(16, 0, 0)
let recVel = SIMD3<Float>(8.0, 0, 2.0)
let recLead = solveBallisticLeadIntercept(shooterPos: origin, targetPos: recPos, targetVel: recVel, speed: 28.0, gravity: g)
var recErr: Float = 999
if let s = recLead {
    let landed = evalVacuumPosition(origin: origin, velocity: s.launchVelocity, gravity: g, time: s.interceptTime)
    recErr = simd_length(landed - (recPos + recVel * s.interceptTime))
}
check(recLead != nil && recErr < 1e-3,
      String(format: "ballistic lead hits receding target (err=%.2e m, t=%.3f s)", recErr, recLead?.interceptTime ?? 0))

// 9. Ballistic lead solver hits approaching target with vertical velocity
let appPos = SIMD3<Float>(34, 4, 6)
let appVel = SIMD3<Float>(-7.0, 1.5, -2.0)
let appLead = solveBallisticLeadIntercept(shooterPos: origin, targetPos: appPos, targetVel: appVel, speed: 26.0, gravity: g)
var appErr: Float = 999
if let s = appLead {
    let landed = evalVacuumPosition(origin: origin, velocity: s.launchVelocity, gravity: g, time: s.interceptTime)
    appErr = simd_length(landed - (appPos + appVel * s.interceptTime))
}
check(appLead != nil && appErr < 1e-3,
      String(format: "ballistic lead hits approaching 3D target (err=%.2e m, t=%.3f s)", appErr, appLead?.interceptTime ?? 0))

// 10. Fast receding target outrunning projectile range returns nil
let fastEscape = solveBallisticLeadIntercept(
    shooterPos: origin,
    targetPos: SIMD3<Float>(45, 0, 0),
    targetVel: SIMD3<Float>(22.0, 0, 0),
    speed: 24.0,
    gravity: g
)
check(fastEscape == nil, "fast receding target beyond ballistic range returns nil")

// 11. Semi-implicit Euler vacuum simulation (drag = 0) matches analytic range tightly
let launch45 = flatPair!.lowArc.launchVelocity
let vacSamples = simulateProjectile(
    origin: origin,
    launchVelocity: launch45,
    config: DragProjectileConfig(gravity: g, dragCoeff: 0.0),
    dt: 1.0 / 240.0,
    maxTime: 10.0,
    stopAtY: 0.0
)
let vacLandX = vacSamples.last?.position.x ?? 0
let vacRangeErr = abs(vacLandX - flatTarget.x)
check(vacRangeErr < 0.15,
      String(format: "Euler vacuum simulation matches analytic range (landX=%.3f m, err=%.3f m)", vacLandX, vacRangeErr))

// 12. Quadratic air drag measurably shortens range and lowers apex vs vacuum
let dragSamples = simulateProjectile(
    origin: origin,
    launchVelocity: launch45,
    config: DragProjectileConfig(gravity: g, dragCoeff: 0.015),
    dt: 1.0 / 240.0,
    maxTime: 10.0,
    stopAtY: 0.0
)
let dragLandX = dragSamples.last?.position.x ?? 0
let vacApex = vacSamples.map { $0.position.y }.max() ?? 0
let dragApex = dragSamples.map { $0.position.y }.max() ?? 0
let rangeShortfall = vacLandX - dragLandX
check(rangeShortfall > 5.0 && dragApex < vacApex,
      String(format: "quadratic drag shortens range by %.2f m (%.2f -> %.2f m) and lowers apex (%.2f -> %.2f m)",
             rangeShortfall, vacLandX, dragLandX, vacApex, dragApex))

// 13. Benchmark + determinism across 100 seeded lead-intercept solves
func runSeededSolves() -> [UInt32] {
    var rng = SplitMix64(seed: 0xBA111571C5000001)
    var bits: [UInt32] = []
    for _ in 0..<100 {
        let tx = rng.nextFloat(in: 12...36)
        let ty = rng.nextFloat(in: -4...6)
        let tz = rng.nextFloat(in: -15...15)
        let vx = rng.nextFloat(in: -6...6)
        let vz = rng.nextFloat(in: -6...6)
        if let sol = solveBallisticLeadIntercept(
            shooterPos: origin,
            targetPos: SIMD3<Float>(tx, ty, tz),
            targetVel: SIMD3<Float>(vx, 0, vz),
            speed: 30.0,
            gravity: g
        ) {
            bits.append(sol.interceptTime.bitPattern)
        } else {
            bits.append(0)
        }
    }
    return bits
}
let t0 = CFAbsoluteTimeGetCurrent()
var benchResult = runSeededSolves()
for _ in 0..<199 {
    benchResult = runSeededSolves()
}
let benchElapsed = CFAbsoluteTimeGetCurrent() - t0
let nsPerLead = (benchElapsed / 20_000.0) * 1e9
let verifyResult = runSeededSolves()
check(benchResult == verifyResult,
      String(format: "determinism & perf: 20k lead solves bit-identical (%.1f ns/solve)", nsPerLead))

if failCount > 0 {
    print("FAILED \(failCount) checks")
    exit(1)
}
print("all checks PASS (\(passCount)/\(passCount))")
