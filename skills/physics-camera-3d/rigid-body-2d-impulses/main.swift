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

func simulateBounce(restitution: Double, duration: Double = 2.5, dt: Double = 1.0 / 120.0) -> [(Double, Double)] {
    var cfg = SolverConfig()
    cfg.gravity = Vec2(0, -9.81)
    cfg.iterations = 8
    cfg.restitutionThreshold = 0.5
    cfg.penetrationSlop = 0.002
    cfg.correctionPercent = 0.6

    var world = PhysicsWorld2D(config: cfg)
    // Static floor with top surface at y = 0.
    world.addBody(RigidBody2D(
        position: Vec2(0, -1.0),
        mass: 0,
        restitution: restitution,
        staticFriction: 0.4,
        dynamicFriction: 0.3,
        shape: .aabb(halfExtents: Vec2(20, 1.0))
    ))
    let ballIdx = world.addBody(RigidBody2D(
        position: Vec2(0, 4.0),
        mass: 1.0,
        restitution: restitution,
        staticFriction: 0.4,
        dynamicFriction: 0.3,
        shape: .circle(radius: 0.3)
    ))

    let steps = Int(duration / dt)
    var samples: [(Double, Double)] = [(0.0, world.bodies[ballIdx].position.y)]
    for s in 1...steps {
        world.step(dt: dt)
        samples.append((Double(s) * dt, world.bodies[ballIdx].position.y))
    }
    return samples
}

func simulateStack(
    iterations: Int,
    slop: Double,
    correctionPercent: Double,
    positionIterations: Int,
    steps: Int = 120,
    dt: Double = 1.0 / 60.0
) -> (topHeights: [Double], maxPens: [Double], finalY: [Double]) {
    var cfg = SolverConfig()
    cfg.gravity = Vec2(0, -9.81)
    cfg.iterations = iterations
    cfg.restitutionThreshold = 0.5
    cfg.penetrationSlop = slop
    cfg.correctionPercent = correctionPercent
    cfg.positionIterations = positionIterations

    var world = PhysicsWorld2D(config: cfg)
    world.addBody(RigidBody2D(
        position: Vec2(0, -1.0),
        mass: 0,
        restitution: 0.0,
        staticFriction: 0.6,
        dynamicFriction: 0.5,
        shape: .aabb(halfExtents: Vec2(10.0, 1.0))
    ))

    // Stack 4 boxes of height 1.0 m (halfExtents 0.5, 0.5), centers at 0.5, 1.5, 2.5, 3.5.
    var boxIndices: [Int] = []
    for k in 0..<4 {
        let idx = world.addBody(RigidBody2D(
            position: Vec2(0, 0.5 + Double(k) * 1.0),
            mass: 1.0,
            restitution: 0.0,
            staticFriction: 0.6,
            dynamicFriction: 0.5,
            shape: .aabb(halfExtents: Vec2(0.5, 0.5))
        ))
        boxIndices.append(idx)
    }

    var topHeights: [Double] = [world.bodies[boxIndices[3]].position.y + 0.5]
    var maxPens: [Double] = [0.0]
    for _ in 0..<steps {
        world.step(dt: dt)
        topHeights.append(world.bodies[boxIndices[3]].position.y + 0.5)
        maxPens.append(world.maxPenetration())
    }
    let finalY = boxIndices.map { world.bodies[$0].position.y }
    return (topHeights, maxPens, finalY)
}

func dumpJSON() {
    let b00 = simulateBounce(restitution: 0.0)
    let b50 = simulateBounce(restitution: 0.5)
    let b85 = simulateBounce(restitution: 0.85)
    let stable = simulateStack(iterations: 14, slop: 0.005, correctionPercent: 0.45, positionIterations: 4)
    let naive = simulateStack(iterations: 1, slop: 0.0, correctionPercent: 0.0, positionIterations: 0)

    func fmtPairs(_ pts: [(Double, Double)]) -> String {
        "[" + pts.map { String(format: "[%.4f,%.5f]", $0.0, $0.1) }.joined(separator: ",") + "]"
    }
    func fmtArr(_ arr: [Double]) -> String {
        "[" + arr.map { String(format: "%.5f", $0) }.joined(separator: ",") + "]"
    }

    let json = """
    {
      "bounce_00": \(fmtPairs(b00)),
      "bounce_50": \(fmtPairs(b50)),
      "bounce_85": \(fmtPairs(b85)),
      "stack_dt": \(1.0 / 60.0),
      "stack_stable_top": \(fmtArr(stable.topHeights)),
      "stack_stable_pen": \(fmtArr(stable.maxPens)),
      "stack_naive_top": \(fmtArr(naive.topHeights)),
      "stack_naive_pen": \(fmtArr(naive.maxPens))
    }
    """
    print(json)
}

if CommandLine.arguments.contains("--dump") {
    dumpJSON()
    exit(0)
}

// 1. Elastic 1D head-on collision: momentum and kinetic energy conserved.
do {
    var cfg = SolverConfig()
    cfg.gravity = .zero
    cfg.iterations = 4
    cfg.restitutionThreshold = 0.0
    var world = PhysicsWorld2D(config: cfg)
    let a = world.addBody(RigidBody2D(position: Vec2(-0.6, 0), velocity: Vec2(4.0, 0), mass: 2.0, restitution: 1.0, staticFriction: 0, dynamicFriction: 0, shape: .circle(radius: 0.5)))
    let b = world.addBody(RigidBody2D(position: Vec2(0.6, 0), velocity: Vec2(-2.0, 0), mass: 3.0, restitution: 1.0, staticFriction: 0, dynamicFriction: 0, shape: .circle(radius: 0.5)))

    let p0 = world.bodies[a].mass * world.bodies[a].velocity.x + world.bodies[b].mass * world.bodies[b].velocity.x
    let ke0 = 0.5 * world.bodies[a].mass * world.bodies[a].velocity.lengthSq + 0.5 * world.bodies[b].mass * world.bodies[b].velocity.lengthSq

    for _ in 0..<20 { world.step(dt: 1.0 / 120.0) }

    let p1 = world.bodies[a].mass * world.bodies[a].velocity.x + world.bodies[b].mass * world.bodies[b].velocity.x
    let ke1 = 0.5 * world.bodies[a].mass * world.bodies[a].velocity.lengthSq + 0.5 * world.bodies[b].mass * world.bodies[b].velocity.lengthSq
    let vA = world.bodies[a].velocity.x
    let vB = world.bodies[b].velocity.x
    check(abs(p1 - p0) < 1e-9 && abs(ke1 - ke0) < 1e-9 && vA < 0 && vB > 0,
          String(format: "elastic collision conserves momentum (dp=%.2e) and KE (dKE=%.2e), vA=%.2f vB=%.2f", abs(p1 - p0), abs(ke1 - ke0), vA, vB))
}

// 2. Perfectly inelastic collision (e = 0): bodies move at shared center-of-mass velocity.
do {
    var cfg = SolverConfig()
    cfg.gravity = .zero
    cfg.iterations = 4
    var world = PhysicsWorld2D(config: cfg)
    let a = world.addBody(RigidBody2D(position: Vec2(-0.55, 0), velocity: Vec2(6.0, 0), mass: 2.0, restitution: 0.0, staticFriction: 0, dynamicFriction: 0, shape: .aabb(halfExtents: Vec2(0.5, 0.5))))
    let b = world.addBody(RigidBody2D(position: Vec2(0.55, 0), velocity: Vec2(0.0, 0), mass: 4.0, restitution: 0.0, staticFriction: 0, dynamicFriction: 0, shape: .aabb(halfExtents: Vec2(0.5, 0.5))))

    for _ in 0..<15 { world.step(dt: 1.0 / 120.0) }

    let expectedV = (2.0 * 6.0 + 4.0 * 0.0) / 6.0
    let vA = world.bodies[a].velocity.x
    let vB = world.bodies[b].velocity.x
    check(abs(vA - expectedV) < 1e-6 && abs(vB - expectedV) < 1e-6,
          String(format: "inelastic collision matches COM velocity %.2f (vA=%.4f, vB=%.4f)", expectedV, vA, vB))
}

// 3. Partial restitution peak height matches e^2 ratio.
do {
    let samples = simulateBounce(restitution: 0.85, duration: 2.5, dt: 1.0 / 120.0)
    // Find first bounce peak after ball touches floor (y < 0.35).
    var hitFloor = false
    var firstPeak = 0.0
    for (_, y) in samples {
        if !hitFloor && y < 0.35 { hitFloor = true }
        if hitFloor && y > firstPeak { firstPeak = y }
    }
    // Initial drop height of bottom of ball: 4.0 - 0.3 = 3.7 m.
    // Expected first rebound center y ~ 0.3 + 0.85^2 * 3.7 = 2.973 m.
    let expectedPeak = 0.3 + 0.85 * 0.85 * 3.7
    let relErr = abs(firstPeak - expectedPeak) / expectedPeak
    check(relErr < 0.05, String(format: "partial restitution e=0.85 first rebound peak=%.3f m (expected %.3f m, err=%.2f%%)", firstPeak, expectedPeak, relErr * 100))
}

// 4. Restitution threshold stops micro-bounce jitter on resting contacts.
do {
    var cfg = SolverConfig()
    cfg.gravity = Vec2(0, -9.81)
    cfg.restitutionThreshold = 1.0
    var world = PhysicsWorld2D(config: cfg)
    world.addBody(RigidBody2D(position: Vec2(0, -1.0), mass: 0, restitution: 0.9, shape: .aabb(halfExtents: Vec2(10, 1))))
    let ball = world.addBody(RigidBody2D(position: Vec2(0, 0.305), velocity: Vec2(0, -0.2), mass: 1.0, restitution: 0.9, shape: .circle(radius: 0.3)))

    var cfgNoThresh = cfg
    cfgNoThresh.restitutionThreshold = 0.0
    var worldNoThresh = PhysicsWorld2D(config: cfgNoThresh)
    worldNoThresh.addBody(RigidBody2D(position: Vec2(0, -1.0), mass: 0, restitution: 0.9, shape: .aabb(halfExtents: Vec2(10, 1))))
    let ballNoThresh = worldNoThresh.addBody(RigidBody2D(position: Vec2(0, 0.305), velocity: Vec2(0, -0.2), mass: 1.0, restitution: 0.9, shape: .circle(radius: 0.3)))

    var maxBounceNoThresh = 0.0
    for _ in 0..<60 {
        world.step(dt: 1.0 / 60.0)
        worldNoThresh.step(dt: 1.0 / 60.0)
        maxBounceNoThresh = max(maxBounceNoThresh, abs(worldNoThresh.bodies[ballNoThresh].velocity.y))
    }

    let vy = abs(world.bodies[ball].velocity.y)
    let yErr = abs(world.bodies[ball].position.y - 0.3)
    check(vy < 1e-4 && yErr < 0.01 && maxBounceNoThresh > 0.3,
          String(format: "restitution threshold kills micro-bounce (|vy|=%.2e, y=%.4f vs no-thresh peak |vy|=%.3f)", vy, world.bodies[ball].position.y, maxBounceNoThresh))
}

// 5. Coulomb dynamic friction decelerates and stops a sliding box.
do {
    var cfg = SolverConfig()
    cfg.gravity = Vec2(0, -9.81)
    cfg.iterations = 8
    var world = PhysicsWorld2D(config: cfg)
    world.addBody(RigidBody2D(position: Vec2(0, -1.0), mass: 0, restitution: 0, staticFriction: 0.5, dynamicFriction: 0.4, shape: .aabb(halfExtents: Vec2(50, 1.0))))
    let box = world.addBody(RigidBody2D(position: Vec2(0, 0.5), velocity: Vec2(5.0, 0), mass: 2.0, restitution: 0, staticFriction: 0.5, dynamicFriction: 0.4, shape: .aabb(halfExtents: Vec2(0.5, 0.5))))

    for _ in 0..<180 { world.step(dt: 1.0 / 60.0) }

    // Expected stopping distance d = v0^2 / (2 * mu_d * g) = 25 / (2 * 0.4 * 9.81) = 3.185 m.
    let expectedDist = 25.0 / (2.0 * 0.4 * 9.81)
    let actualX = world.bodies[box].position.x
    let finalVx = abs(world.bodies[box].velocity.x)
    check(finalVx < 1e-4 && abs(actualX - expectedDist) / expectedDist < 0.08,
          String(format: "Coulomb friction stops sliding box at x=%.3f m (theory %.3f m, |vx|=%.2e)", actualX, expectedDist, finalVx))
}

// 6. Static friction holds a box against a gentle horizontal push below mu_s * N.
do {
    var cfg = SolverConfig()
    cfg.gravity = Vec2(0, -9.81)
    cfg.iterations = 8
    var world = PhysicsWorld2D(config: cfg)
    world.addBody(RigidBody2D(position: Vec2(0, -1.0), mass: 0, restitution: 0, staticFriction: 0.6, dynamicFriction: 0.4, shape: .aabb(halfExtents: Vec2(20, 1.0))))
    let box = world.addBody(RigidBody2D(position: Vec2(0, 0.5), velocity: .zero, mass: 1.0, restitution: 0, staticFriction: 0.6, dynamicFriction: 0.4, shape: .aabb(halfExtents: Vec2(0.5, 0.5))))

    // Max static friction force = 0.6 * 1.0 * 9.81 = 5.886 N. Push with 3.0 N.
    for _ in 0..<60 {
        world.bodies[box].force = Vec2(3.0, 0)
        world.step(dt: 1.0 / 60.0)
    }
    let driftX = abs(world.bodies[box].position.x)
    check(driftX < 0.01, String(format: "static friction holds box under sub-threshold force (driftX=%.4f m)", driftX))
}

// 7. 4-box vertical stack remains stable over 120 steps with < 1% drift.
do {
    let stable = simulateStack(iterations: 14, slop: 0.005, correctionPercent: 0.45, positionIterations: 4, steps: 120, dt: 1.0 / 60.0)
    let nominalTop = 4.0
    let finalTop = stable.topHeights.last ?? 0.0
    let driftPct = abs(finalTop - nominalTop) / nominalTop * 100.0
    let peakPen = stable.maxPens.max() ?? 0.0
    check(driftPct < 1.0 && peakPen < 0.02,
          String(format: "4-box stack stable over 120 steps: top=%.4f m (drift=%.3f%%, maxPen=%.4f m)", finalTop, driftPct, peakPen))
}

// 8. Naive solver without positional correction / low iterations drifts significantly more than stable solver.
do {
    let stable = simulateStack(iterations: 14, slop: 0.005, correctionPercent: 0.45, positionIterations: 4, steps: 120, dt: 1.0 / 60.0)
    let naive = simulateStack(iterations: 1, slop: 0.0, correctionPercent: 0.0, positionIterations: 0, steps: 120, dt: 1.0 / 60.0)
    let stableErr = abs((stable.topHeights.last ?? 0) - 4.0)
    let naiveErr = abs((naive.topHeights.last ?? 0) - 4.0)
    check(naiveErr > stableErr * 5.0 && naiveErr > 0.1,
          String(format: "slop + iterations beats naive solver (stableErr=%.4f m vs naiveErr=%.4f m)", stableErr, naiveErr))
}

// 9. Heavy vs light elastic collision obeys mass impulse ratio.
do {
    var cfg = SolverConfig()
    cfg.gravity = .zero
    cfg.iterations = 4
    cfg.restitutionThreshold = 0.0
    var world = PhysicsWorld2D(config: cfg)
    let heavy = world.addBody(RigidBody2D(position: Vec2(-0.55, 0), velocity: Vec2(5.0, 0), mass: 100.0, restitution: 1.0, staticFriction: 0, dynamicFriction: 0, shape: .circle(radius: 0.5)))
    let light = world.addBody(RigidBody2D(position: Vec2(0.55, 0), velocity: .zero, mass: 1.0, restitution: 1.0, staticFriction: 0, dynamicFriction: 0, shape: .circle(radius: 0.5)))

    let vH0 = world.bodies[heavy].velocity.x
    for _ in 0..<10 { world.step(dt: 1.0 / 120.0) }
    let dvH = abs(world.bodies[heavy].velocity.x - vH0)
    let dvL = abs(world.bodies[light].velocity.x)
    let ratio = dvL / max(dvH, 1e-12)
    // Impulse J is equal and opposite, so |dvL| / |dvH| == mHeavy / mLight == 100.
    check(abs(ratio - 100.0) < 1e-4 && world.bodies[light].velocity.x > 9.8,
          String(format: "heavy vs light impulse ratio=%.3f (expected 100.0, vLight=%.3f)", ratio, world.bodies[light].velocity.x))
}

// 10. Infinite-mass static floor never moves or gains velocity.
do {
    var cfg = SolverConfig()
    cfg.gravity = Vec2(0, -9.81)
    var world = PhysicsWorld2D(config: cfg)
    let floor = world.addBody(RigidBody2D(position: Vec2(0, -1.0), mass: 0, restitution: 0.7, shape: .aabb(halfExtents: Vec2(10, 1))))
    world.addBody(RigidBody2D(position: Vec2(0, 3.0), velocity: Vec2(0, -20.0), mass: 50.0, restitution: 0.7, shape: .circle(radius: 0.5)))

    for _ in 0..<90 { world.step(dt: 1.0 / 60.0) }
    check(world.bodies[floor].position == Vec2(0, -1.0) && world.bodies[floor].velocity == .zero,
          "infinite-mass static floor remains completely immovable")
}

// 11. Circle-inside-AABB deep penetration still resolves cleanly without NaN.
do {
    var cfg = SolverConfig()
    cfg.gravity = .zero
    cfg.penetrationSlop = 0.0
    cfg.correctionPercent = 0.8
    cfg.positionIterations = 4
    var world = PhysicsWorld2D(config: cfg)
    world.addBody(RigidBody2D(position: Vec2(0, 0), mass: 0, restitution: 0.0, shape: .aabb(halfExtents: Vec2(1.0, 1.0))))
    let c = world.addBody(RigidBody2D(position: Vec2(0.1, 0.2), mass: 1.0, restitution: 0.0, shape: .circle(radius: 0.3)))

    for _ in 0..<20 { world.step(dt: 1.0 / 60.0) }
    let pos = world.bodies[c].position
    let finite = pos.x.isFinite && pos.y.isFinite
    let outside = abs(pos.x) >= 1.25 || abs(pos.y) >= 1.25
    check(finite && outside,
          String(format: "deep circle-inside-AABB resolves cleanly to (%.3f, %.3f)", pos.x, pos.y))
}

// 12. Determinism: two identical runs yield bit-identical state.
do {
    let run1 = simulateStack(iterations: 12, slop: 0.005, correctionPercent: 0.45, positionIterations: 3, steps: 120)
    let run2 = simulateStack(iterations: 12, slop: 0.005, correctionPercent: 0.45, positionIterations: 3, steps: 120)
    check(run1.finalY == run2.finalY && run1.topHeights == run2.topHeights,
          "deterministic solver produces bit-identical final stack positions")
}

// Quick micro-benchmark: 20-body world stepped 1000 times.
do {
    var cfg = SolverConfig()
    cfg.iterations = 10
    var world = PhysicsWorld2D(config: cfg)
    world.addBody(RigidBody2D(position: Vec2(0, -1), mass: 0, shape: .aabb(halfExtents: Vec2(30, 1))))
    for i in 0..<20 {
        let col = i % 5
        let row = i / 5
        world.addBody(RigidBody2D(position: Vec2(Double(col) * 1.15 - 2.3, 0.5 + Double(row) * 1.02), mass: 1.0, restitution: 0.1, shape: .aabb(halfExtents: Vec2(0.5, 0.5))))
    }
    let t0 = Date().timeIntervalSinceReferenceDate
    for _ in 0..<1000 { world.step(dt: 1.0 / 60.0) }
    let elapsedMs = (Date().timeIntervalSinceReferenceDate - t0) * 1000.0
    print(String(format: "BENCH (Apple Silicon laptop class): 20 bodies x 1000 steps (10 iters) = %.2f ms (%.3f ms/step)", elapsedMs, elapsedMs / 1000.0))
}

if failed > 0 {
    print("\(failed) check(s) FAILED, \(passed) passed")
    exit(1)
}
print("(\(passed)/\(passed)) all checks PASS")
