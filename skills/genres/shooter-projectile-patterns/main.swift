import Foundation
import simd

var passedChecks = 0

func check(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
    passedChecks += 1
}

func dumpPatternsJSON() {
    let dt: Float = 1.0 / 60.0
    let arena = ArenaBounds(halfWidth: 220, halfHeight: 220)
    let origin = SIMD2<Float>(0, 0)
    let playerPos = SIMD2<Float>(0, 150)
    let playerRadius: Float = 6.0

    struct DumpBullet: Codable {
        let x: Float
        let y: Float
        let vx: Float
        let vy: Float
        let r: Float
        let age: Float
    }
    struct DumpPanel: Codable {
        let title: String
        let subtitle: String
        let activeCount: Int
        let peakActive: Int
        let minGap: Float
        let safetyRatio: Float
        let isFair: Bool
        let playerX: Float
        let playerY: Float
        let playerR: Float
        let ringRadius: Float
        let bullets: [DumpBullet]
    }

    func collect(_ pool: BulletPool) -> [DumpBullet] {
        pool.activeBullets().map {
            DumpBullet(x: $0.position.x, y: $0.position.y, vx: $0.velocity.x, vy: $0.velocity.y, r: $0.radius, age: $0.age)
        }
    }

    var panels: [DumpPanel] = []

    // Panel 1: Radial Ring (3 staggered rings at r = 50, 100, 150 so outer ring sits right on r = 150)
    do {
        var pool = BulletPool(capacity: 512, bounds: arena)
        for wave in 0..<3 {
            PatternEmitter.emitRadialRing(
                into: &pool,
                origin: origin,
                count: 16,
                speed: 120,
                baseAngle: Float(wave) * (Float.pi / 16.0),
                radius: 5.0
            )
            for _ in 0..<25 { pool.step(dt: dt) }
        }
        let rep = DodgeCorridorAnalyzer.analyzeRing(pool: pool, center: origin, ringRadius: 150, bandHalfWidth: 16, playerHitboxRadius: playerRadius)
        panels.append(DumpPanel(
            title: "1. Radial Ring (16-way staggered)",
            subtitle: String(format: "Min gap %.1f px (%.1fx hitbox) | %@", rep.minGapWidth, rep.safetyRatio, rep.isFair ? "Fair" : "Tight"),
            activeCount: pool.activeCount,
            peakActive: pool.peakActive,
            minGap: rep.minGapWidth,
            safetyRatio: rep.safetyRatio,
            isFair: rep.isFair,
            playerX: playerPos.x,
            playerY: playerPos.y,
            playerR: playerRadius,
            ringRadius: 150,
            bullets: collect(pool)
        ))
    }

    // Panel 2: 4-Arm Spiral
    do {
        var pool = BulletPool(capacity: 512, bounds: arena)
        var t: Float = 0
        for stepIdx in 0..<85 {
            if stepIdx % 5 == 0 {
                PatternEmitter.emitMultiArmSpiral(
                    into: &pool,
                    origin: origin,
                    arms: 4,
                    speed: 145,
                    baseAngle: 0,
                    angularVelocity: 1.65,
                    time: t,
                    radius: 4.5
                )
            }
            pool.step(dt: dt)
            t += dt
        }
        let rep = DodgeCorridorAnalyzer.analyzeRing(pool: pool, center: origin, ringRadius: 150, bandHalfWidth: 16, playerHitboxRadius: playerRadius)
        panels.append(DumpPanel(
            title: "2. 4-Arm Rotating Spiral",
            subtitle: String(format: "Active %d | Ring gap %.1f px (%.1fx)", pool.activeCount, rep.minGapWidth, rep.safetyRatio),
            activeCount: pool.activeCount,
            peakActive: pool.peakActive,
            minGap: rep.minGapWidth,
            safetyRatio: rep.safetyRatio,
            isFair: rep.isFair,
            playerX: playerPos.x,
            playerY: playerPos.y,
            playerR: playerRadius,
            ringRadius: 150,
            bullets: collect(pool)
        ))
    }

    // Panel 3: Aimed Fan Spread + Sine-Wave Ribbon
    do {
        var pool = BulletPool(capacity: 512, bounds: arena)
        let target = SIMD2<Float>(35, 145)
        for volley in 0..<4 {
            PatternEmitter.emitAimedFan(
                into: &pool,
                origin: origin,
                target: target,
                count: 7,
                totalArc: Float.pi * 0.42,
                speed: 135,
                radius: 5.0
            )
            if volley % 2 == 0 {
                PatternEmitter.emitSineRibbon(
                    into: &pool,
                    origin: origin,
                    count: 2,
                    baseAngle: atan2(target.y, target.x),
                    speed: 120,
                    lateralAmp: 26,
                    lateralFreq: 6.0,
                    phaseStep: Float.pi,
                    radius: 4.0
                )
            }
            for _ in 0..<18 { pool.step(dt: dt) }
        }
        let rep = DodgeCorridorAnalyzer.analyzeRing(pool: pool, center: origin, ringRadius: 150, bandHalfWidth: 20, playerHitboxRadius: playerRadius)
        panels.append(DumpPanel(
            title: "3. Aimed 7-Way Fan + Sine Ribbon",
            subtitle: String(format: "Centered on player | Min gap %.1f px", rep.minGapWidth),
            activeCount: pool.activeCount,
            peakActive: pool.peakActive,
            minGap: rep.minGapWidth,
            safetyRatio: rep.safetyRatio,
            isFair: rep.isFair,
            playerX: target.x,
            playerY: target.y,
            playerR: playerRadius,
            ringRadius: 150,
            bullets: collect(pool)
        ))
    }

    // Panel 4: Rose / Petal Burst
    do {
        var pool = BulletPool(capacity: 512, bounds: arena)
        for wave in 0..<2 {
            PatternEmitter.emitRoseBurst(
                into: &pool,
                origin: origin,
                count: 48,
                petals: 5,
                baseSpeed: 125,
                speedAmp: 48,
                baseAngle: Float(wave) * (Float.pi / 5.0),
                radius: 4.2
            )
            let steps = (wave == 0) ? 38 : 34
            for _ in 0..<steps { pool.step(dt: dt) }
        }
        let rep = DodgeCorridorAnalyzer.analyzeRing(pool: pool, center: origin, ringRadius: 150, bandHalfWidth: 22, playerHitboxRadius: playerRadius)
        panels.append(DumpPanel(
            title: "4. 5-Petal Rose Burst (48 bullets/wave)",
            subtitle: String(format: "Active %d | Polar speed 77..173 u/s", pool.activeCount),
            activeCount: pool.activeCount,
            peakActive: pool.peakActive,
            minGap: rep.minGapWidth,
            safetyRatio: rep.safetyRatio,
            isFair: rep.isFair,
            playerX: playerPos.x,
            playerY: playerPos.y,
            playerR: playerRadius,
            ringRadius: 150,
            bullets: collect(pool)
        ))
    }

    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? enc.encode(panels), let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

func runStats() {
    let dt: Float = 1.0 / 60.0
    let arena = ArenaBounds(halfWidth: 260, halfHeight: 260)

    // 1) Ring corridor fairness sweep
    for count in [12, 16, 24, 36, 90] {
        var pool = BulletPool(capacity: 256, bounds: arena)
        PatternEmitter.emitRadialRing(into: &pool, origin: .zero, count: count, speed: 160, radius: 6.0)
        for _ in 0..<60 { pool.step(dt: dt) } // radius = 160
        let rep = DodgeCorridorAnalyzer.analyzeRing(pool: pool, ringRadius: 160, bandHalfWidth: 10, playerHitboxRadius: 5.0)
        print(String(format: "RING count=%2d minGap=%6.2f safetyRatio=%5.2fx fair=%@",
                     count, rep.minGapWidth, rep.safetyRatio, rep.isFair ? "YES" : "NO"))
    }

    // 2) Zero-alloc pool throughput benchmark: 2048 capacity, 600 ticks
    var benchPool = BulletPool(capacity: 2048, bounds: ArenaBounds(halfWidth: 800, halfHeight: 800))
    for i in 0..<125 {
        PatternEmitter.emitRadialRing(into: &benchPool, origin: .zero, count: 16, speed: 40 + Float(i % 5) * 10, baseAngle: Float(i) * 0.1)
    }
    let activeStart = benchPool.activeCount
    let frames = 600
    let t0 = Date()
    for _ in 0..<frames {
        benchPool.step(dt: dt)
    }
    let elapsedMs = Date().timeIntervalSince(t0) * 1000.0
    let usPerFrame = elapsedMs * 1000.0 / Double(frames)
    print(String(format: "BENCH bullets=%d frames=%d totalMs=%.3f usPerFrame=%.2f",
                 activeStart, frames, elapsedMs, usPerFrame))
}

if CommandLine.arguments.contains("--dump") {
    dumpPatternsJSON()
    exit(0)
}

if CommandLine.arguments.contains("--stats") {
    runStats()
    exit(0)
}

// MARK: - Verification Checks

let dt: Float = 1.0 / 60.0

// 1. Radial ring emits exact N evenly spaced bullets around 2*pi
do {
    var pool = BulletPool(capacity: 64)
    let n = 12
    let emitted = PatternEmitter.emitRadialRing(into: &pool, origin: .zero, count: n, speed: 120, baseAngle: 0.2)
    let angles = pool.activeBullets().map { atan2($0.velocity.y, $0.velocity.x) }
    var spacingOK = true
    let expectedStep = PatternEmitter.twoPi / Float(n)
    for i in 0..<n {
        let next = (i + 1) % n
        var diff = angles[next] - angles[i]
        if diff < 0 { diff += PatternEmitter.twoPi }
        if abs(diff - expectedStep) > 1e-4 { spacingOK = false }
    }
    let speedOK = pool.activeBullets().allSatisfy { abs(simd_length($0.velocity) - 120.0) < 1e-3 }
    check(emitted == n && pool.activeCount == n && spacingOK && speedOK,
          "radial ring must emit exact N evenly spaced bullets at constant speed")
}

// 2. Multi-arm spiral rotates arm angles smoothly each volley
do {
    var pool = BulletPool(capacity: 64)
    let omega: Float = 1.8
    let volleyDt: Float = 0.25
    PatternEmitter.emitMultiArmSpiral(into: &pool, origin: .zero, arms: 4, speed: 100, baseAngle: 0, angularVelocity: omega, time: 0)
    PatternEmitter.emitMultiArmSpiral(into: &pool, origin: .zero, arms: 4, speed: 100, baseAngle: 0, angularVelocity: omega, time: volleyDt)
    let a0 = atan2(pool.storage[0].velocity.y, pool.storage[0].velocity.x)
    let a1 = atan2(pool.storage[4].velocity.y, pool.storage[4].velocity.x)
    let delta = a1 - a0
    check(pool.activeCount == 8 && abs(delta - omega * volleyDt) < 1e-4,
          "spiral arm angle must advance smoothly by angularVelocity * dt")
}

// 3. Aimed fan centers exact middle bullet on target direction with symmetric wings
do {
    var pool = BulletPool(capacity: 32)
    let origin = SIMD2<Float>(10, -20)
    let target = SIMD2<Float>(90, 60)
    let arc: Float = 0.8
    PatternEmitter.emitAimedFan(into: &pool, origin: origin, target: target, count: 5, totalArc: arc, speed: 150)
    let aimDir = simd_normalize(target - origin)
    let midDir = simd_normalize(pool.storage[2].velocity)
    let wing0 = atan2(pool.storage[0].velocity.y, pool.storage[0].velocity.x)
    let wingMid = atan2(pool.storage[2].velocity.y, pool.storage[2].velocity.x)
    let wing4 = atan2(pool.storage[4].velocity.y, pool.storage[4].velocity.x)
    let symOK = abs((wingMid - wing0) - arc * 0.5) < 1e-4 && abs((wing4 - wingMid) - arc * 0.5) < 1e-4
    check(pool.activeCount == 5 && simd_dot(aimDir, midDir) > 0.99999 && symOK,
          "odd aimed fan must center exact middle bullet on target with symmetric outer wings")
}

// 4. Sine-wave ribbon oscillates laterally around forward axis with expected amplitude
do {
    var pool = BulletPool(capacity: 16, bounds: ArenaBounds(halfWidth: 600, halfHeight: 600))
    let amp: Float = 30.0
    let freq: Float = 2.0 * Float.pi // 1 Hz -> peaks at t=0.25 (+amp) and t=0.75 (-amp)
    PatternEmitter.emitSineRibbon(into: &pool, origin: .zero, count: 1, baseAngle: 0, speed: 100, lateralAmp: amp, lateralFreq: freq, phaseStep: 0)
    for _ in 0..<15 { pool.step(dt: dt) } // t = 0.25s
    let yQuarter = pool.storage[0].position.y
    let xQuarter = pool.storage[0].position.x
    for _ in 0..<30 { pool.step(dt: dt) } // t = 0.75s
    let yThreeQuarter = pool.storage[0].position.y
    check(abs(xQuarter - 25.0) < 0.05 && abs(yQuarter - amp) < 0.1 && abs(yThreeQuarter + amp) < 0.1,
          "sine-wave bullet must oscillate laterally by +-amp around forward axis")
}

// 5. Rose/petal burst modulates radial speed with exact petal maxima
do {
    var pool = BulletPool(capacity: 128)
    let petals = 4
    let count = 32 // 8 bullets per petal cycle -> index 0,8,16,24 are peaks; 4,12,20,28 are troughs
    PatternEmitter.emitRoseBurst(into: &pool, origin: .zero, count: count, petals: petals, baseSpeed: 120, speedAmp: 40)
    let peakSpeed = simd_length(pool.storage[0].velocity)
    let troughSpeed = simd_length(pool.storage[4].velocity)
    let peak2Speed = simd_length(pool.storage[8].velocity)
    check(pool.activeCount == count && abs(peakSpeed - 160) < 1e-3 && abs(troughSpeed - 80) < 1e-3 && abs(peak2Speed - 160) < 1e-3,
          "rose burst must modulate speed between baseSpeed-amp and baseSpeed+amp across petals")
}

// 6. Fixed-capacity pool enforces hard ceiling and records drops without exceeding capacity
do {
    var pool = BulletPool(capacity: 20)
    let emitted = PatternEmitter.emitRadialRing(into: &pool, origin: .zero, count: 35, speed: 100)
    check(emitted == 20 && pool.activeCount == 20 && pool.droppedCount == 15 && pool.storage.count == 20,
          "pool must cap active bullets at capacity, drop overflow cleanly, and never grow storage")
}

// 7. Bounds recycling returns activeCount to exactly 0 once bullets exit arena
do {
    var pool = BulletPool(capacity: 64, bounds: ArenaBounds(halfWidth: 100, halfHeight: 100))
    PatternEmitter.emitRadialRing(into: &pool, origin: .zero, count: 24, speed: 200, radius: 4.0)
    let activeBefore = pool.activeCount
    for _ in 0..<60 { pool.step(dt: dt) } // 1.0s * 200 u/s = 200 > 104
    check(activeBefore == 24 && pool.activeCount == 0,
          "all bullets exiting arena bounds must be recycled back to activeCount == 0")
}

// 8. Pool recycling sustains totalSpawned >> capacity across waves with zero drops
do {
    var pool = BulletPool(capacity: 40, bounds: ArenaBounds(halfWidth: 120, halfHeight: 120))
    for _ in 0..<10 {
        PatternEmitter.emitRadialRing(into: &pool, origin: .zero, count: 20, speed: 220, radius: 4.0)
        for _ in 0..<45 { pool.step(dt: dt) } // Clears arena before wave 3 overlaps
    }
    check(pool.totalSpawned == 200 && pool.droppedCount == 0 && pool.peakActive <= 40,
          "recycled pool should emit 200 bullets through a 40-slot buffer with 0 drops")
}

// 9. Dodge-corridor analyzer confirms standard 16-bullet ring is fair (gap > 2x player diameter)
do {
    var pool = BulletPool(capacity: 64, bounds: ArenaBounds(halfWidth: 300, halfHeight: 300))
    PatternEmitter.emitRadialRing(into: &pool, origin: .zero, count: 16, speed: 160, radius: 6.0)
    for _ in 0..<60 { pool.step(dt: dt) } // all 16 bullets at radius = 160
    let rep = DodgeCorridorAnalyzer.analyzeRing(pool: pool, ringRadius: 160, bandHalfWidth: 10, playerHitboxRadius: 5.0)
    // Circumference = 2*pi*160 = 1005.31, / 16 = 62.83, minus 2*6 = 50.83 >> 20 (2x diameter 10)
    check(rep.bulletsOnRing == 16 && rep.isFair && rep.minGapWidth > 45.0 && rep.safetyRatio > 4.5,
          "standard 16-bullet ring must pass dodge-corridor fairness check with wide gap")
}

// 10. Dodge-corridor analyzer flags impossible zero-gap wall as unfair
do {
    var pool = BulletPool(capacity: 128, bounds: ArenaBounds(halfWidth: 300, halfHeight: 300))
    // 90 bullets of radius 6 at r=160 -> spacing 11.17 < diameter 12 -> overlapping impossible wall!
    PatternEmitter.emitRadialRing(into: &pool, origin: .zero, count: 90, speed: 160, radius: 6.0)
    for _ in 0..<60 { pool.step(dt: dt) }
    let rep = DodgeCorridorAnalyzer.analyzeRing(pool: pool, ringRadius: 160, bandHalfWidth: 10, playerHitboxRadius: 5.0)
    check(rep.bulletsOnRing == 90 && !rep.isFair && rep.minGapWidth <= 0.0,
          "overlapping zero-gap bullet wall must be flagged as unfair with minGapWidth <= 0")
}

// 11. Determinism: identical multi-pattern wave produces bit-for-bit identical bullet state
do {
    func simulate() -> [Bullet] {
        var pool = BulletPool(capacity: 512, bounds: ArenaBounds(halfWidth: 260, halfHeight: 260))
        var t: Float = 0
        for tick in 0..<90 {
            if tick % 15 == 0 {
                PatternEmitter.emitMultiArmSpiral(into: &pool, origin: .zero, arms: 4, speed: 140, baseAngle: 0.1, angularVelocity: 1.4, time: t)
            }
            if tick == 20 {
                PatternEmitter.emitAimedFan(into: &pool, origin: .zero, target: SIMD2<Float>(60, 140), count: 5, totalArc: 0.9, speed: 160)
            }
            if tick == 40 {
                PatternEmitter.emitRoseBurst(into: &pool, origin: .zero, count: 24, petals: 5, baseSpeed: 120, speedAmp: 35)
            }
            pool.step(dt: dt)
            t += dt
        }
        return Array(pool.activeBullets())
    }
    let runA = simulate()
    let runB = simulate()
    check(!runA.isEmpty && runA == runB, "identical multi-pattern simulation must be bit-for-bit deterministic")
}

// 12. Performance sanity: stepping 2000 pooled bullets averages well under 0.5 ms per frame
do {
    var pool = BulletPool(capacity: 2048, bounds: ArenaBounds(halfWidth: 900, halfHeight: 900))
    for i in 0..<125 {
        PatternEmitter.emitRadialRing(into: &pool, origin: .zero, count: 16, speed: 30 + Float(i % 5) * 8)
    }
    let t0 = Date()
    for _ in 0..<120 { pool.step(dt: dt) }
    let msPerFrame = Date().timeIntervalSince(t0) * 1000.0 / 120.0
    check(pool.activeCount == 2000 && msPerFrame < 0.5,
          "2000 pooled bullets should update well under 0.5 ms/frame, got \(msPerFrame) ms")
}

print("shooter-projectile-patterns: \(passedChecks) checks, all checks PASS")
