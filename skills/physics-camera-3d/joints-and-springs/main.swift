import Foundation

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

func makeChain(links: Int = 6, linkLen: Double = 0.45, compliance: Double = 0.0, angleLimitDeg: Double? = 35.0) -> ChainWorld2D {
    var world = ChainWorld2D()
    world.gravity = Vec2(0, -9.81)
    world.linearDrag = 0.12

    // Start horizontal along +X from pinned anchor at (0, 0).
    for i in 0...links {
        let invMass = (i == 0) ? 0.0 : 1.0
        world.particles.append(Particle2D(position: Vec2(Double(i) * linkLen, 0.0), invMass: invMass))
    }
    for i in 0..<links {
        world.distanceConstraints.append(DistanceConstraint(
            indexA: i,
            indexB: i + 1,
            restLength: linkLen,
            compliance: compliance
        ))
    }
    if let limitDeg = angleLimitDeg {
        let lim = limitDeg * .pi / 180.0
        for i in 1..<links {
            world.angleConstraints.append(AngleLimitConstraint(
                prevIndex: i - 1,
                pivotIndex: i,
                nextIndex: i + 1,
                minAngle: -lim,
                maxAngle: lim
            ))
        }
    }
    return world
}

func simulateSpring(zeta: Double, omega0: Double = 6.0, duration: Double = 2.5, dt: Double = 1.0 / 120.0) -> (times: [Double], sim: [Double], exact: [Double]) {
    let params = SpringParams.fromFrequency(omega0: omega0, zeta: zeta, mass: 1.0)
    var s = SpringDamper1D(position: 1.0, velocity: 0.0, target: 0.0, params: params)
    let steps = Int(duration / dt)
    var times: [Double] = [0.0]
    var sim: [Double] = [1.0]
    var exact: [Double] = [1.0]
    for i in 1...steps {
        s.step(dt: dt)
        let t = Double(i) * dt
        times.append(t)
        sim.append(s.position)
        exact.append(SpringDamper1D.analyticalDisplacement(t: t, x0: 1.0, v0: 0.0, omega0: omega0, zeta: zeta))
    }
    return (times, sim, exact)
}

func dumpJSON() {
    let u = simulateSpring(zeta: 0.2)
    let c = simulateSpring(zeta: 1.0)
    let o = simulateSpring(zeta: 2.0)

    var chain = makeChain(links: 6, linkLen: 0.45, compliance: 0.0, angleLimitDeg: 35.0)
    let dt = 1.0 / 60.0
    let snapSteps = [0, 12, 24, 38, 56, 80]
    var snapshots: [(Double, [[Double]])] = []
    var tipTrail: [[Double]] = []
    for stepIdx in 0...90 {
        if snapSteps.contains(stepIdx) {
            let pts = chain.particles.map { [$0.position.x, $0.position.y] }
            snapshots.append((Double(stepIdx) * dt, pts))
        }
        if let last = chain.particles.last {
            tipTrail.append([last.position.x, last.position.y])
        }
        chain.step(dt: dt, iterations: 8, substeps: 4)
    }

    func fmtArr(_ a: [Double]) -> String {
        "[" + a.map { String(format: "%.5f", $0) }.joined(separator: ",") + "]"
    }
    func fmtPts(_ pts: [[Double]]) -> String {
        "[" + pts.map { String(format: "[%.4f,%.4f]", $0[0], $0[1]) }.joined(separator: ",") + "]"
    }
    let snapsJson = "[" + snapshots.map { String(format: "{\"t\":%.3f,\"pts\":%@}", $0.0, fmtPts($0.1)) }.joined(separator: ",") + "]"

    let json = """
    {
      "times": \(fmtArr(u.times)),
      "under_sim": \(fmtArr(u.sim)),
      "under_exact": \(fmtArr(u.exact)),
      "crit_sim": \(fmtArr(c.sim)),
      "crit_exact": \(fmtArr(c.exact)),
      "over_sim": \(fmtArr(o.sim)),
      "over_exact": \(fmtArr(o.exact)),
      "chain_snapshots": \(snapsJson),
      "tip_trail": \(fmtPts(tipTrail))
    }
    """
    print(json)
}

if CommandLine.arguments.contains("--dump") {
    dumpJSON()
    exit(0)
}

// 1. SpringParams formula recovers exact omega0 and zeta.
do {
    let p = SpringParams.fromFrequency(omega0: 8.5, zeta: 0.35, mass: 2.5)
    check(abs(p.omega0 - 8.5) < 1e-12 && abs(p.zeta - 0.35) < 1e-12,
          String(format: "SpringParams formula exact (omega0=%.4f, zeta=%.4f, k=%.2f, c=%.2f)", p.omega0, p.zeta, p.stiffness, p.damping))
}

// 2. Underdamped (zeta = 0.2) overshoots zero and matches analytical solution closely.
do {
    let r = simulateSpring(zeta: 0.2, omega0: 6.0, duration: 2.5, dt: 1.0 / 120.0)
    let minVal = r.sim.min() ?? 0.0
    var maxErr = 0.0
    for i in r.sim.indices { maxErr = max(maxErr, abs(r.sim[i] - r.exact[i])) }
    check(minVal < -0.45 && maxErr < 0.03,
          String(format: "underdamped zeta=0.2 overshoots to %.3f (max analytical err=%.4f)", minVal, maxErr))
}

// 3. Critically damped (zeta = 1.0) has zero overshoot and settles within 2% fastest.
do {
    let crit = simulateSpring(zeta: 1.0, omega0: 6.0, duration: 3.0, dt: 1.0 / 120.0)
    let over = simulateSpring(zeta: 2.0, omega0: 6.0, duration: 3.0, dt: 1.0 / 120.0)
    let minCrit = crit.sim.min() ?? 0.0
    let settleCrit = crit.times.enumerated().first(where: { abs(crit.sim[$0.offset]) < 0.02 })?.element ?? 99.0
    let settleOver = over.times.enumerated().first(where: { abs(over.sim[$0.offset]) < 0.02 })?.element ?? 99.0
    check(minCrit >= -1e-6 && settleCrit < settleOver && settleCrit < 1.05,
          String(format: "critically damped zero overshoot (min=%.2e), settles in %.3fs vs overdamped %.3fs", minCrit, settleCrit, settleOver))
}

// 4. Overdamped (zeta = 2.0) has zero overshoot and tracks analytical curve accurately.
do {
    let over = simulateSpring(zeta: 2.0, omega0: 6.0, duration: 3.0, dt: 1.0 / 120.0)
    let minOver = over.sim.min() ?? 0.0
    var maxErr = 0.0
    for i in over.sim.indices { maxErr = max(maxErr, abs(over.sim[i] - over.exact[i])) }
    check(minOver >= -1e-6 && maxErr < 0.015 && over.sim.last! < 0.05,
          String(format: "overdamped zeta=2.0 no overshoot (min=%.4f, analytical maxErr=%.4f)", minOver, maxErr))
}

// 5. Critically damped semi-implicit Euler matches analytical within O(dt) bound (< 0.02 at 120 Hz) and halves at 240 Hz.
do {
    let c120 = simulateSpring(zeta: 1.0, omega0: 6.0, duration: 2.5, dt: 1.0 / 120.0)
    let c240 = simulateSpring(zeta: 1.0, omega0: 6.0, duration: 2.5, dt: 1.0 / 240.0)
    var err120 = 0.0
    for i in c120.sim.indices { err120 = max(err120, abs(c120.sim[i] - c120.exact[i])) }
    var err240 = 0.0
    for i in c240.sim.indices { err240 = max(err240, abs(c240.sim[i] - c240.exact[i])) }
    check(err120 < 0.02 && err240 < err120 * 0.55,
          String(format: "semi-implicit Euler O(dt) convergence (120Hz err=%.4f, 240Hz err=%.4f)", err120, err240))
}

// 6. Distance constraint maintains length error < 1e-3 across 8 iterations on 6-link chain.
do {
    var chain = makeChain(links: 6, linkLen: 0.45, compliance: 0.0, angleLimitDeg: nil)
    var peakLenErr = 0.0
    for _ in 0..<180 {
        chain.step(dt: 1.0 / 60.0, iterations: 8, substeps: 4)
        peakLenErr = max(peakLenErr, chain.maxDistanceError())
    }
    check(peakLenErr < 1e-3, String(format: "6-link distance chain peak length error=%.2e m (< 1e-3)", peakLenErr))
}

// 7. Pinned anchor particle never moves.
do {
    var chain = makeChain(links: 6, linkLen: 0.45, compliance: 0.0, angleLimitDeg: 35.0)
    for _ in 0..<120 { chain.step(dt: 1.0 / 60.0, iterations: 8, substeps: 4) }
    check(chain.particles[0].position == .zero && chain.particles[0].velocity == .zero,
          "pinned anchor remains fixed at (0, 0)")
}

// 8. XPBD compliance stretches elastically compared to stiff alpha = 0.
do {
    var stiff = makeChain(links: 1, linkLen: 1.0, compliance: 0.0, angleLimitDeg: nil)
    var soft = makeChain(links: 1, linkLen: 1.0, compliance: 0.008, angleLimitDeg: nil)
    // Hang straight down.
    stiff.particles[1].position = Vec2(0, -1.0)
    soft.particles[1].position = Vec2(0, -1.0)
    for _ in 0..<120 {
        stiff.step(dt: 1.0 / 60.0, iterations: 8, substeps: 4)
        soft.step(dt: 1.0 / 60.0, iterations: 8, substeps: 4)
    }
    let stiffLen = (stiff.particles[1].position - stiff.particles[0].position).length
    let softLen = (soft.particles[1].position - soft.particles[0].position).length
    // Analytic static stretch under gravity mg = 9.81 with compliance alpha = 0.008: dL = alpha * mg = 0.0785 m.
    check(abs(stiffLen - 1.0) < 1e-4 && softLen > 1.05 && softLen < 1.12,
          String(format: "XPBD compliance stretches under gravity (stiff=%.4f m, soft=%.4f m, theory ~1.078 m)", stiffLen, softLen))
}

// 9. Angle limit constraint keeps joint bends within [-35 deg, +35 deg].
do {
    var chain = makeChain(links: 6, linkLen: 0.45, compliance: 0.0, angleLimitDeg: 35.0)
    var maxViolRad = 0.0
    for _ in 0..<180 {
        chain.step(dt: 1.0 / 60.0, iterations: 10, substeps: 4)
        maxViolRad = max(maxViolRad, chain.maxAngleViolation())
    }
    let maxViolDeg = maxViolRad * 180.0 / .pi
    check(maxViolDeg < 1.0, String(format: "angle limit clamps all joints within +-35 deg (max violation=%.3f deg)", maxViolDeg))
}

// 10. Sub-stepping vs single-step stability at high stiffness (k = 8000, dt = 1/30).
do {
    // omega0 = sqrt(8000) = 89.44 rad/s. At dt = 1/30, omega0 * dt = 2.98 > 2.0 -> semi-implicit Euler diverges!
    let params = SpringParams(mass: 1.0, stiffness: 8000.0, damping: 10.0)
    var single = SpringDamper1D(position: 1.0, velocity: 0.0, target: 0.0, params: params)
    var subbed = SpringDamper1D(position: 1.0, velocity: 0.0, target: 0.0, params: params)
    for _ in 0..<30 {
        single.step(dt: 1.0 / 30.0, substeps: 1)
        subbed.step(dt: 1.0 / 30.0, substeps: 8)
    }
    let singleMag = abs(single.position)
    let subbedMag = abs(subbed.position)
    check((singleMag > 10.0 || !singleMag.isFinite) && subbedMag < 0.1,
          String(format: "high stiffness k=8000 @30Hz: 1-step blows up (|x|=%.2e) vs 8 substeps stable (|x|=%.4f)", singleMag, subbedMag))
}

// 11. Multi-link chain remains bounded and finite over 300 steps.
do {
    var chain = makeChain(links: 6, linkLen: 0.45, compliance: 0.0, angleLimitDeg: 35.0)
    for _ in 0..<300 { chain.step(dt: 1.0 / 60.0, iterations: 8, substeps: 4) }
    let maxReach = 6.0 * 0.45 + 0.05
    let allOk = chain.particles.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite && $0.position.length <= maxReach }
    check(allOk, String(format: "6-link chain stays finite and within reach %.2f m over 300 steps", maxReach))
}

// 12. Determinism: two identical runs yield bit-identical particle positions.
do {
    var c1 = makeChain(links: 6, linkLen: 0.45, compliance: 0.0005, angleLimitDeg: 35.0)
    var c2 = makeChain(links: 6, linkLen: 0.45, compliance: 0.0005, angleLimitDeg: 35.0)
    for _ in 0..<120 {
        c1.step(dt: 1.0 / 60.0, iterations: 8, substeps: 4)
        c2.step(dt: 1.0 / 60.0, iterations: 8, substeps: 4)
    }
    let pos1 = c1.particles.map { $0.position }
    let pos2 = c2.particles.map { $0.position }
    check(pos1 == pos2, "deterministic chain solver produces bit-identical particle positions")
}

// Micro-benchmark: 6-link chain x 2000 steps (8 iters, 4 substeps).
do {
    var chain = makeChain(links: 6, linkLen: 0.45, compliance: 0.0, angleLimitDeg: 35.0)
    let t0 = Date().timeIntervalSinceReferenceDate
    for _ in 0..<2000 { chain.step(dt: 1.0 / 60.0, iterations: 8, substeps: 4) }
    let ms = (Date().timeIntervalSinceReferenceDate - t0) * 1000.0
    print(String(format: "BENCH (Apple Silicon laptop class): 6-link XPBD+angle chain x 2000 steps (8 iters x 4 sub) = %.2f ms (%.4f ms/step)", ms, ms / 2000.0))
}

if failed > 0 {
    print("\(failed) check(s) FAILED, \(passed) passed")
    exit(1)
}
print("(\(passed)/\(passed)) all checks PASS")
