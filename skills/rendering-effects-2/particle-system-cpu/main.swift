import Foundation
import simd

var passCount = 0
var failCount = 0

func check(_ condition: Bool, _ label: String) {
    if condition {
        passCount += 1
        print("[PASS] \(label)")
    } else {
        failCount += 1
        print("[FAIL] \(label)")
    }
}

func dumpJSON() {
    // 1. Cone Flame snapshot
    let flameCfg = ParticleEmitterConfig(
        shape: .cone(origin: SIMD3<Float>(0, -1.2, 0), direction: SIMD3<Float>(0, 1, 0), halfAngleRadians: 0.42, planarXY: true),
        speedRange: 1.8...3.8,
        lifetimeRange: 0.6...1.1,
        baseSizeRange: 0.6...1.2,
        gravity: SIMD3<Float>(0, 1.6, 0), // buoyancy lift
        quadraticDrag: 0.35,
        turbulenceStrength: 2.2,
        turbulenceFrequency: 1.9,
        sizeOverLife: FloatCurve([
            FloatKeyframe(time: 0.0, value: 0.45),
            FloatKeyframe(time: 0.35, value: 1.0),
            FloatKeyframe(time: 1.0, value: 0.15),
        ]),
        colorOverLife: ColorCurve([
            ColorKeyframe(time: 0.0, color: SIMD4<Float>(1.0, 0.96, 0.72, 1.0)),
            ColorKeyframe(time: 0.4, color: SIMD4<Float>(1.0, 0.50, 0.12, 0.88)),
            ColorKeyframe(time: 0.8, color: SIMD4<Float>(0.78, 0.15, 0.08, 0.45)),
            ColorKeyframe(time: 1.0, color: SIMD4<Float>(0.25, 0.12, 0.12, 0.0)),
        ])
    )
    let flameSys = CPUParticleSystem(capacity: 256, seed: 101, config: flameCfg)
    for _ in 0..<45 {
        flameSys.emit(count: 5)
        flameSys.step(dt: 1.0 / 60.0)
    }

    // 2. Ring Shockwave snapshot
    let ringCfg = ParticleEmitterConfig(
        shape: .ring(origin: .zero, normal: SIMD3<Float>(0, 0, 1), radius: 0.65),
        speedRange: 1.6...2.5,
        lifetimeRange: 0.55...0.85,
        baseSizeRange: 0.5...0.95,
        gravity: .zero,
        quadraticDrag: 1.15,
        turbulenceStrength: 0.45,
        turbulenceFrequency: 2.4,
        sizeOverLife: FloatCurve([
            FloatKeyframe(time: 0.0, value: 0.35),
            FloatKeyframe(time: 0.25, value: 1.0),
            FloatKeyframe(time: 1.0, value: 0.2),
        ]),
        colorOverLife: ColorCurve([
            ColorKeyframe(time: 0.0, color: SIMD4<Float>(0.75, 0.98, 1.0, 1.0)),
            ColorKeyframe(time: 0.45, color: SIMD4<Float>(0.20, 0.76, 1.0, 0.85)),
            ColorKeyframe(time: 1.0, color: SIMD4<Float>(0.18, 0.25, 0.85, 0.0)),
        ])
    )
    let ringSys = CPUParticleSystem(capacity: 256, seed: 202, config: ringCfg)
    ringSys.emit(count: 110)
    for _ in 0..<18 { ringSys.step(dt: 1.0 / 60.0) }
    ringSys.emit(count: 65)
    for _ in 0..<8 { ringSys.step(dt: 1.0 / 60.0) }

    // 3. Burst Sparks with gravity + death sub-emitter snapshot
    let sparkCfg = ParticleEmitterConfig(
        shape: .pointBurst(origin: SIMD3<Float>(0, 0.45, 0), planarXY: true),
        speedRange: 2.2...4.4,
        lifetimeRange: 0.35...0.70,
        baseSizeRange: 0.45...0.85,
        gravity: SIMD3<Float>(0, -6.5, 0),
        quadraticDrag: 0.30,
        turbulenceStrength: 0.0,
        sizeOverLife: FloatCurve([
            FloatKeyframe(time: 0.0, value: 1.0),
            FloatKeyframe(time: 0.7, value: 0.6),
            FloatKeyframe(time: 1.0, value: 0.1),
        ]),
        colorOverLife: ColorCurve([
            ColorKeyframe(time: 0.0, color: SIMD4<Float>(1.0, 0.98, 0.78, 1.0)),
            ColorKeyframe(time: 0.5, color: SIMD4<Float>(1.0, 0.72, 0.20, 0.9)),
            ColorKeyframe(time: 1.0, color: SIMD4<Float>(0.95, 0.28, 0.08, 0.0)),
        ]),
        deathSubEmitter: DeathSubEmitter(count: 3, speedRange: 0.9...1.8, lifetimeRange: 0.22...0.38, sizeScale: 0.55, planarXY: true)
    )
    let sparkSys = CPUParticleSystem(capacity: 300, seed: 303, config: sparkCfg)
    sparkSys.emit(count: 68)
    for _ in 0..<26 { sparkSys.step(dt: 1.0 / 60.0) }

    func particlesJSON(_ sys: CPUParticleSystem) -> String {
        var items: [String] = []
        for i in 0..<sys.activeCount {
            let p = sys.particles[i]
            items.append(String(
                format: "{\"x\":%.4f,\"y\":%.4f,\"vx\":%.4f,\"vy\":%.4f,\"s\":%.4f,\"r\":%.3f,\"g\":%.3f,\"b\":%.3f,\"a\":%.3f,\"c\":%d}",
                p.position.x, p.position.y, p.velocity.x, p.velocity.y, p.size,
                p.color.x, p.color.y, p.color.z, p.color.w, p.isChild ? 1 : 0
            ))
        }
        return "[\(items.joined(separator: ","))]"
    }

    // 4. Curves over normalized lifetime t in [0, 1]
    let curveSamples = 51
    var tVals: [Float] = []
    var sizeVals: [Float] = []
    var alphaVals: [Float] = []
    var speedNoDrag: [Float] = []
    var speedMidDrag: [Float] = []
    var speedHighDrag: [Float] = []

    let dtSim: Float = 1.0 / Float(curveSamples - 1)
    var v0: Float = 1.0
    var v1: Float = 1.0
    var v2: Float = 1.0
    for i in 0..<curveSamples {
        let t = Float(i) / Float(curveSamples - 1)
        tVals.append(t)
        sizeVals.append(flameCfg.sizeOverLife.evaluate(t))
        alphaVals.append(flameCfg.colorOverLife.evaluate(t).w)
        speedNoDrag.append(v0)
        speedMidDrag.append(v1)
        speedHighDrag.append(v2)
        // Step normalized speed under drag=0.0, 2.0, 6.0
        v0 = v0 / (1.0 + 0.0 * v0 * dtSim)
        v1 = v1 / (1.0 + 2.0 * v1 * dtSim)
        v2 = v2 / (1.0 + 6.0 * v2 * dtSim)
    }

    func arrJSON(_ vals: [Float]) -> String {
        "[" + vals.map { String(format: "%.4f", $0) }.joined(separator: ",") + "]"
    }

    print("{")
    print("  \"flame\": \(particlesJSON(flameSys)),")
    print("  \"ring\": \(particlesJSON(ringSys)),")
    print("  \"sparks\": \(particlesJSON(sparkSys)),")
    print("  \"curves\": {")
    print("    \"t\": \(arrJSON(tVals)),")
    print("    \"size\": \(arrJSON(sizeVals)),")
    print("    \"alpha\": \(arrJSON(alphaVals)),")
    print("    \"speed_drag0\": \(arrJSON(speedNoDrag)),")
    print("    \"speed_drag2\": \(arrJSON(speedMidDrag)),")
    print("    \"speed_drag6\": \(arrJSON(speedHighDrag))")
    print("  }")
    print("}")
}

func runTests() {
    // Check 1: Capacity cap never exceeded even on oversized burst
    do {
        let sys = CPUParticleSystem(capacity: 128, seed: 42)
        let spawned1 = sys.emit(count: 500)
        let spawned2 = sys.emit(count: 50)
        check(
            sys.activeCount == 128 && spawned1 == 128 && spawned2 == 0,
            "capacity cap 128 never exceeded on 500+50 oversized burst"
        )
    }

    // Check 2: O(1) swap-remove compacts active slice cleanly with zero dead holes
    do {
        let cfg = ParticleEmitterConfig(
            shape: .pointBurst(origin: .zero),
            lifetimeRange: 0.2...1.0,
            gravity: .zero,
            quadraticDrag: 0
        )
        let sys = CPUParticleSystem(capacity: 200, seed: 77, config: cfg)
        sys.emit(count: 150)
        sys.step(dt: 0.55) // roughly half expire
        var noDeadHoles = true
        for i in 0..<sys.activeCount {
            if sys.particles[i].age >= sys.particles[i].lifetime {
                noDeadHoles = false
                break
            }
        }
        check(
            noDeadHoles && sys.activeCount > 0 && sys.activeCount < 150 && (sys.activeCount + sys.totalExpired == 150),
            "O(1) swap-remove compacted \(sys.activeCount) live + \(sys.totalExpired) expired with zero dead holes"
        )
    }

    // Check 3: Cone emitter angles stay strictly within halfAngleRadians
    do {
        let axis = simd_normalize(SIMD3<Float>(0.3, 1.0, -0.2))
        let halfAngle: Float = 0.35 // ~20 degrees
        let cfg = ParticleEmitterConfig(
            shape: .cone(origin: .zero, direction: axis, halfAngleRadians: halfAngle, planarXY: false),
            speedRange: 3.0...6.0,
            gravity: .zero,
            quadraticDrag: 0
        )
        let sys = CPUParticleSystem(capacity: 512, seed: 99, config: cfg)
        sys.emit(count: 512)
        var maxObserved: Float = 0
        for i in 0..<sys.activeCount {
            let dir = simd_normalize(sys.particles[i].velocity)
            let cosA = max(-1.0, min(1.0, simd_dot(dir, axis)))
            let angle = acos(cosA)
            if angle > maxObserved { maxObserved = angle }
        }
        check(
            maxObserved <= halfAngle + 1e-4 && maxObserved > halfAngle * 0.75,
            String(format: "cone emitter angles strictly within %.3f rad (max observed %.3f rad)", halfAngle, maxObserved)
        )
    }

    // Check 4: Ring emitter spawns at exact radius in ring plane
    do {
        let center = SIMD3<Float>(1.5, -0.5, 2.0)
        let normal = simd_normalize(SIMD3<Float>(0.2, 1.0, 0.3))
        let radius: Float = 2.5
        let cfg = ParticleEmitterConfig(
            shape: .ring(origin: center, normal: normal, radius: radius),
            speedRange: 2.0...2.0
        )
        let sys = CPUParticleSystem(capacity: 256, seed: 123, config: cfg)
        sys.emit(count: 256)
        var maxRadErr: Float = 0
        var maxPlaneErr: Float = 0
        for i in 0..<sys.activeCount {
            let offset = sys.particles[i].position - center
            maxRadErr = max(maxRadErr, abs(simd_length(offset) - radius))
            maxPlaneErr = max(maxPlaneErr, abs(simd_dot(offset, normal)))
        }
        check(
            maxRadErr < 1e-4 && maxPlaneErr < 1e-4,
            String(format: "ring emitter spawns on circle radius=%.2f (radErr=%.1e, planeErr=%.1e)", radius, maxRadErr, maxPlaneErr)
        )
    }

    // Check 5: Particles expire cleanly and activeCount returns to 0
    do {
        let cfg = ParticleEmitterConfig(lifetimeRange: 0.1...0.5)
        let sys = CPUParticleSystem(capacity: 100, seed: 5, config: cfg)
        sys.emit(count: 100)
        for _ in 0..<40 { sys.step(dt: 0.02) } // 0.8s > 0.5s max lifetime
        check(
            sys.activeCount == 0 && sys.totalExpired == 100,
            "all 100 particles expire cleanly and activeCount returns to 0"
        )
    }

    // Check 6: Size keyframe curve interpolates exact start, mid, and end values
    do {
        let curve = FloatCurve([
            FloatKeyframe(time: 0.0, value: 0.2),
            FloatKeyframe(time: 0.4, value: 1.0),
            FloatKeyframe(time: 1.0, value: 0.0),
        ])
        let s0 = curve.evaluate(0.0)
        let sMid1 = curve.evaluate(0.2)  // halfway between 0.2 and 1.0 -> 0.6
        let sPeak = curve.evaluate(0.4)  // 1.0
        let sMid2 = curve.evaluate(0.7)  // halfway between 1.0 and 0.0 -> 0.5
        let sEnd = curve.evaluate(1.0)   // 0.0
        check(
            abs(s0 - 0.2) < 1e-5 && abs(sMid1 - 0.6) < 1e-5 && abs(sPeak - 1.0) < 1e-5 &&
            abs(sMid2 - 0.5) < 1e-5 && abs(sEnd - 0.0) < 1e-5,
            "size curve interpolates exact start/mid/peak/end keyframes"
        )
    }

    // Check 7: RGBA color/alpha curve interpolates exact start, mid, and end values
    do {
        let cCurve = ColorCurve([
            ColorKeyframe(time: 0.0, color: SIMD4<Float>(1.0, 0.0, 0.0, 1.0)),
            ColorKeyframe(time: 0.5, color: SIMD4<Float>(0.0, 1.0, 0.0, 0.5)),
            ColorKeyframe(time: 1.0, color: SIMD4<Float>(0.0, 0.0, 1.0, 0.0)),
        ])
        let c0 = cCurve.evaluate(0.0)
        let c25 = cCurve.evaluate(0.25)
        let c50 = cCurve.evaluate(0.5)
        let c100 = cCurve.evaluate(1.0)
        let ok = simd_distance(c0, SIMD4<Float>(1, 0, 0, 1)) < 1e-5 &&
                 simd_distance(c25, SIMD4<Float>(0.5, 0.5, 0, 0.75)) < 1e-5 &&
                 simd_distance(c50, SIMD4<Float>(0, 1, 0, 0.5)) < 1e-5 &&
                 simd_distance(c100, SIMD4<Float>(0, 0, 1, 0)) < 1e-5
        check(ok, "RGBA color/alpha curve interpolates exact start, quarter, mid, and end values")
    }

    // Check 8: Gravity accelerates velocity downwards monotonically
    do {
        let cfg = ParticleEmitterConfig(
            shape: .cone(origin: .zero, direction: SIMD3<Float>(0, 1, 0), halfAngleRadians: 0.0),
            speedRange: 5.0...5.0,
            lifetimeRange: 2.0...2.0,
            gravity: SIMD3<Float>(0, -9.81, 0),
            quadraticDrag: 0.0
        )
        let sys = CPUParticleSystem(capacity: 8, seed: 11, config: cfg)
        sys.emit(count: 1)
        let vy0 = sys.particles[0].velocity.y
        sys.step(dt: 0.5)
        let vy1 = sys.particles[0].velocity.y
        let expected = vy0 - 9.81 * 0.5
        check(
            abs(vy1 - expected) < 1e-4 && vy1 < vy0,
            String(format: "gravity accelerates vy from %.2f to %.3f (expected %.3f)", vy0, vy1, expected)
        )
    }

    // Check 9: Quadratic drag slows fast particles strictly without reversing direction
    do {
        let cfg = ParticleEmitterConfig(
            shape: .cone(origin: .zero, direction: SIMD3<Float>(1, 0, 0), halfAngleRadians: 0.0),
            speedRange: 50.0...50.0,
            lifetimeRange: 10.0...10.0,
            gravity: .zero,
            quadraticDrag: 10.0 // extreme drag
        )
        let sys = CPUParticleSystem(capacity: 8, seed: 22, config: cfg)
        sys.emit(count: 1)
        let initialVx = sys.particles[0].velocity.x
        var neverReversed = true
        var prevVx = initialVx
        for _ in 0..<20 {
            sys.step(dt: 0.25) // deliberately huge dt
            let vx = sys.particles[0].velocity.x
            if vx <= 0 || vx >= prevVx {
                neverReversed = false
                break
            }
            prevVx = vx
        }
        check(
            neverReversed && prevVx < initialVx * 0.01 && prevVx > 0,
            String(format: "quadratic drag slows speed %.1f -> %.4f without reversing on huge dt", initialVx, prevVx)
        )
    }

    // Check 10: Wind turbulence perturbs trajectories off straight ballistic axis
    do {
        let cfg = ParticleEmitterConfig(
            shape: .cone(origin: .zero, direction: SIMD3<Float>(0, 1, 0), halfAngleRadians: 0.0),
            speedRange: 2.0...2.0,
            lifetimeRange: 2.0...2.0,
            gravity: .zero,
            quadraticDrag: 0.0,
            turbulenceStrength: 3.5,
            turbulenceFrequency: 1.5
        )
        let sys = CPUParticleSystem(capacity: 8, seed: 33, config: cfg)
        sys.emit(count: 1)
        for _ in 0..<30 { sys.step(dt: 1.0 / 60.0) }
        let lateralOffset = hypot(sys.particles[0].position.x, sys.particles[0].position.z)
        check(
            lateralOffset > 0.05,
            String(format: "wind turbulence deflects straight particle laterally by %.3f units", lateralOffset)
        )
    }

    // Check 11: Death sub-emitter spawns child sparks on parent expiry without infinite recursion
    do {
        let cfg = ParticleEmitterConfig(
            shape: .cone(origin: .zero, direction: SIMD3<Float>(0, 1, 0), halfAngleRadians: 0.0),
            speedRange: 2.0...2.0,
            lifetimeRange: 0.15...0.15,
            gravity: .zero,
            quadraticDrag: 0.0,
            deathSubEmitter: DeathSubEmitter(count: 4, speedRange: 1.0...2.0, lifetimeRange: 0.2...0.2)
        )
        let sys = CPUParticleSystem(capacity: 64, seed: 44, config: cfg)
        sys.emit(count: 5)
        sys.step(dt: 0.16) // all 5 parents expire -> 20 children spawned
        let childrenAfterParentDeath = sys.activeCount
        let allMarkedChild = (0..<sys.activeCount).allSatisfy { sys.particles[$0].isChild }
        // Advance past child lifetime; children must NOT spawn grandchildren
        sys.step(dt: 0.25)
        check(
            childrenAfterParentDeath == 20 && allMarkedChild && sys.totalSubSpawned == 20 && sys.activeCount == 0,
            "death sub-emitter spawned 20 child sparks on 5 parent deaths and terminated cleanly"
        )
    }

    // Check 12: Determinism across identical seeds
    do {
        func simulate(seed: UInt64) -> [Particle] {
            let cfg = ParticleEmitterConfig(
                shape: .cone(origin: SIMD3<Float>(1, 0, 0), direction: SIMD3<Float>(0, 1, 0), halfAngleRadians: 0.5),
                speedRange: 1.5...4.5,
                lifetimeRange: 0.3...0.8,
                gravity: SIMD3<Float>(0, -9.81, 0),
                quadraticDrag: 0.4,
                turbulenceStrength: 1.8,
                deathSubEmitter: DeathSubEmitter(count: 2)
            )
            let sys = CPUParticleSystem(capacity: 256, seed: seed, config: cfg)
            for _ in 0..<40 {
                sys.emit(count: 4)
                sys.step(dt: 1.0 / 60.0)
            }
            return Array(sys.particles[0..<sys.activeCount])
        }
        let a = simulate(seed: 0xDEADBEEF)
        let b = simulate(seed: 0xDEADBEEF)
        let exact = a.count == b.count && !a.isEmpty && zip(a, b).allSatisfy {
            $0.position == $1.position && $0.velocity == $1.velocity &&
            $0.color == $1.color && $0.size == $1.size && $0.age == $1.age
        }
        check(exact, "determinism: identical seeds produce bit-identical state across \(a.count) live particles")
    }

    // Benchmark: 10,000 active particles stepped for 60 frames (Apple Silicon laptop class)
    do {
        let cap = 10_000
        let cfg = ParticleEmitterConfig(
            shape: .pointBurst(origin: .zero),
            speedRange: 1.0...6.0,
            lifetimeRange: 0.8...1.6,
            gravity: SIMD3<Float>(0, -9.81, 0),
            quadraticDrag: 0.35,
            turbulenceStrength: 1.5
        )
        let sys = CPUParticleSystem(capacity: cap, seed: 1337, config: cfg)
        sys.emit(count: cap)
        let frames = 60
        let t0 = Date()
        for _ in 0..<frames {
            sys.step(dt: 1.0 / 60.0)
            if sys.activeCount < cap {
                sys.emit(count: cap - sys.activeCount)
            }
        }
        let totalMs = Date().timeIntervalSince(t0) * 1000.0
        let msPerFrame = totalMs / Double(frames)
        let nsPerParticle = (msPerFrame * 1_000_000.0) / Double(cap)
        print(String(format: "[BENCH] 10,000 particles x %d frames: %.2f ms total (%.3f ms/frame, %.1f ns/particle)",
                     frames, totalMs, msPerFrame, nsPerParticle))
    }

    if failCount > 0 {
        print("\(failCount) check(s) FAILED")
        exit(1)
    }
    print("\(passCount)/\(passCount) checks passed - all checks PASS")
}

if CommandLine.arguments.contains("--dump") {
    dumpJSON()
} else {
    runTests()
}
