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
    let camera = SIMD3<Float>(0, 0, 10)

    // 1. Curved sword-slash arc (22 points)
    let slashCfg = TrailConfig(
        capacity: 32,
        minSegmentDistance: 0.05,
        maxLifetime: 1.0,
        baseWidth: 0.42,
        tailWidthRatio: 0.04,
        widthTaperExponent: 1.35,
        alphaFadeExponent: 1.2,
        maxMiterLimit: 1.6,
        clampMiter: true
    )
    let slash = TrailRibbon(config: slashCfg)
    var slashSpine: [SIMD3<Float>] = []
    let steps = 22
    for i in 0..<steps {
        let t = Float(i) / Float(steps - 1)
        let angle = -0.75 * Float.pi + t * 1.15 * Float.pi
        let radius = 1.35 + 0.55 * t
        let x = cos(angle) * radius
        let y = sin(angle) * radius * 0.82 + 0.15 * sin(t * Float.pi * 2.0)
        let p = SIMD3<Float>(x, y, 0)
        if slash.emit(position: p) {
            slashSpine.append(p)
        }
    }
    let slashMesh = slash.buildMesh(cameraPosition: camera)

    // 2. Sharp 170-deg hairpin turn: uncapped vs clamped miter
    let hairpinPts: [SIMD3<Float>] = [
        SIMD3<Float>(-1.6, -0.55, 0),
        SIMD3<Float>(-0.4, -0.20, 0),
        SIMD3<Float>(0.95, 0.0, 0),
        SIMD3<Float>(-0.4, 0.24, 0),
        SIMD3<Float>(-1.6, 0.62, 0),
    ]

    func buildHairpin(clamp: Bool, limit: Float) -> RibbonMesh {
        let cfg = TrailConfig(
            capacity: 16,
            minSegmentDistance: 0.01,
            maxLifetime: 5.0,
            baseWidth: 0.36,
            tailWidthRatio: 1.0,
            widthTaperExponent: 1.0,
            alphaFadeExponent: 1.0,
            maxMiterLimit: limit,
            clampMiter: clamp
        )
        let tr = TrailRibbon(config: cfg)
        for p in hairpinPts { tr.emit(position: p) }
        return tr.buildMesh(cameraPosition: camera)
    }

    let uncappedMesh = buildHairpin(clamp: false, limit: 20.0)
    let clampedMesh = buildHairpin(clamp: true, limit: 1.6)

    func meshToJSON(_ m: RibbonMesh) -> String {
        let verts = m.vertices.map { v in
            String(format: "{\"x\":%.5f,\"y\":%.5f,\"u\":%.5f,\"v\":%.1f,\"a\":%.5f}",
                   v.position.x, v.position.y, v.uv.x, v.uv.y, v.alpha)
        }.joined(separator: ",")
        let idxs = m.indices.map { String($0) }.joined(separator: ",")
        return "{\"vertices\":[\(verts)],\"indices\":[\(idxs)]}"
    }

    func ptsToJSON(_ pts: [SIMD3<Float>]) -> String {
        let items = pts.map { String(format: "[%.5f,%.5f]", $0.x, $0.y) }.joined(separator: ",")
        return "[\(items)]"
    }

    print("{")
    print("  \"slash_spine\": \(ptsToJSON(slashSpine)),")
    print("  \"slash_mesh\": \(meshToJSON(slashMesh)),")
    print("  \"hairpin_spine\": \(ptsToJSON(hairpinPts)),")
    print("  \"hairpin_uncapped\": \(meshToJSON(uncappedMesh)),")
    print("  \"hairpin_clamped\": \(meshToJSON(clampedMesh))")
    print("}")
}

func runTests() {
    let camera = SIMD3<Float>(0, 0, 10)

    // Check 1: Fewer than 2 points emits 0 triangles and 0 vertices
    do {
        let trail = TrailRibbon(config: TrailConfig(capacity: 16, minSegmentDistance: 0.05))
        let m0 = trail.buildMesh(cameraPosition: camera)
        trail.emit(position: SIMD3<Float>(0, 0, 0))
        let m1 = trail.buildMesh(cameraPosition: camera)
        check(
            m0.vertices.isEmpty && m0.triangleCount == 0 &&
            m1.vertices.isEmpty && m1.triangleCount == 0,
            "fewer than 2 points emits 0 vertices and 0 triangles"
        )
    }

    // Check 2: N points emits exact 2*N vertices and 2*(N-1) triangles
    do {
        let n = 12
        let trail = TrailRibbon(config: TrailConfig(capacity: 32, minSegmentDistance: 0.05))
        for i in 0..<n {
            trail.emit(position: SIMD3<Float>(Float(i) * 0.25, sin(Float(i) * 0.4), 0))
        }
        let mesh = trail.buildMesh(cameraPosition: camera)
        check(
            mesh.vertices.count == 2 * n && mesh.triangleCount == 2 * (n - 1) && mesh.indices.count == 6 * (n - 1),
            "N=\(n) points emits exact \(2 * n) vertices and \(2 * (n - 1)) triangles"
        )
    }

    // Check 3: Min-distance filter drops redundant micro-samples
    do {
        let trail = TrailRibbon(config: TrailConfig(capacity: 16, minSegmentDistance: 0.2))
        let a0 = trail.emit(position: SIMD3<Float>(0, 0, 0))
        let a1 = trail.emit(position: SIMD3<Float>(0.05, 0.02, 0))
        let a2 = trail.emit(position: SIMD3<Float>(0.15, 0.0, 0))
        let a3 = trail.emit(position: SIMD3<Float>(0.21, 0.0, 0))
        check(
            a0 && !a1 && !a2 && a3 && trail.count == 2,
            "min-distance filter drops micro-samples and keeps accepted anchors (count=\(trail.count))"
        )
    }

    // Check 4: Expired points drop cleanly in FIFO ring order (including wrap-around)
    do {
        let trail = TrailRibbon(config: TrailConfig(capacity: 5, minSegmentDistance: 0.05, maxLifetime: 0.30))
        for i in 0..<7 {
            trail.step(dt: 0.10)
            trail.emit(position: SIMD3<Float>(Float(i), 0, 0))
        }
        // After wrap-around: oldest points had age >= 0.30 dropped, newest points have ages 0.2, 0.1, 0.0
        let ages = (0..<trail.count).map { trail.point(at: $0).age }
        let xs = (0..<trail.count).map { trail.point(at: $0).position.x }
        let ordered = zip(xs, xs.dropFirst()).allSatisfy { $0 < $1 }
        let allValid = ages.allSatisfy { $0 < 0.30 + 1e-5 }
        trail.step(dt: 0.35)
        check(
            ordered && allValid && xs.last == 6.0 && trail.count == 0,
            "expired points drop cleanly in FIFO ring order across wrap-around"
        )
    }

    // Check 5: Width tapers monotonically from head to tail
    do {
        let trail = TrailRibbon(config: TrailConfig(
            capacity: 16, minSegmentDistance: 0.05, baseWidth: 0.6,
            tailWidthRatio: 0.1, widthTaperExponent: 1.5
        ))
        for i in 0..<10 {
            trail.emit(position: SIMD3<Float>(Float(i) * 0.4, 0, 0))
        }
        let mesh = trail.buildMesh(cameraPosition: camera)
        var widths: [Float] = []
        for i in 0..<10 {
            let w = simd_distance(mesh.vertices[i * 2].position, mesh.vertices[i * 2 + 1].position)
            widths.append(w)
        }
        let monotonic = zip(widths, widths.dropFirst()).allSatisfy { $0 < $1 + 1e-5 }
        let tailOK = abs(widths.first! - 0.06) < 1e-4
        let headOK = abs(widths.last! - 0.60) < 1e-4
        check(
            monotonic && tailOK && headOK,
            String(format: "width tapers monotonically from tail (%.3f) to head (%.3f)", widths.first!, widths.last!)
        )
    }

    // Check 6: Alpha fades monotonically from head to tail
    do {
        let trail = TrailRibbon(config: TrailConfig(
            capacity: 16, minSegmentDistance: 0.05, alphaFadeExponent: 1.3
        ))
        for i in 0..<8 {
            trail.emit(position: SIMD3<Float>(Float(i) * 0.3, 0, 0))
        }
        let mesh = trail.buildMesh(cameraPosition: camera)
        let alphas = (0..<8).map { mesh.vertices[$0 * 2].alpha }
        let monotonic = zip(alphas, alphas.dropFirst()).allSatisfy { $0 < $1 }
        check(
            monotonic && abs(alphas.first! - 0.0) < 1e-5 && abs(alphas.last! - 1.0) < 1e-5,
            "alpha fades monotonically from 0.0 at tail to 1.0 at head"
        )
    }

    // Check 7: Arc-length UVs span [0, 1] monotonically even with non-uniform spacing
    do {
        let trail = TrailRibbon(config: TrailConfig(capacity: 16, minSegmentDistance: 0.01))
        let xs: [Float] = [0.0, 0.1, 0.3, 1.0, 2.0] // total length = 2.0
        for x in xs { trail.emit(position: SIMD3<Float>(x, 0, 0)) }
        let mesh = trail.buildMesh(cameraPosition: camera)
        let us = (0..<xs.count).map { mesh.vertices[$0 * 2].uv.x }
        let expected: [Float] = [0.0, 0.05, 0.15, 0.50, 1.0]
        let matchesArc = zip(us, expected).allSatisfy { abs($0 - $1) < 1e-4 }
        let vEdgesOK = (0..<xs.count).allSatisfy {
            mesh.vertices[$0 * 2].uv.y == 0.0 && mesh.vertices[$0 * 2 + 1].uv.y == 1.0
        }
        check(
            matchesArc && vEdgesOK,
            "arc-length UVs match cumulative distance [0, 1] across non-uniform spacing"
        )
    }

    // Check 8: Sharp 170-deg hairpin turn miter stays clamped below maxMiterLimit
    do {
        let halfAngle: Float = 5.0 * Float.pi / 180.0 // 170 deg interior reversal -> 10 deg apex
        let p0 = SIMD3<Float>(-2.0, -2.0 * tan(halfAngle), 0)
        let p1 = SIMD3<Float>(0.0, 0.0, 0)
        let p2 = SIMD3<Float>(-2.0, 2.0 * tan(halfAngle), 0)

        let limit: Float = 1.6
        let baseW: Float = 0.4
        let clampedTrail = TrailRibbon(config: TrailConfig(
            capacity: 8, minSegmentDistance: 0.01, baseWidth: baseW,
            tailWidthRatio: 1.0, maxMiterLimit: limit, clampMiter: true
        ))
        let uncappedTrail = TrailRibbon(config: TrailConfig(
            capacity: 8, minSegmentDistance: 0.01, baseWidth: baseW,
            tailWidthRatio: 1.0, maxMiterLimit: 50.0, clampMiter: false
        ))
        for p in [p0, p1, p2] {
            clampedTrail.emit(position: p)
            uncappedTrail.emit(position: p)
        }
        let mClamped = clampedTrail.buildMesh(cameraPosition: camera)
        let mUncapped = uncappedTrail.buildMesh(cameraPosition: camera)

        let clampedHalfSpan = 0.5 * simd_distance(mClamped.vertices[2].position, mClamped.vertices[3].position)
        let uncappedHalfSpan = 0.5 * simd_distance(mUncapped.vertices[2].position, mUncapped.vertices[3].position)
        let maxAllowed = 0.5 * baseW * limit + 1e-4
        let spikeRatio = uncappedHalfSpan / (0.5 * baseW)
        let clampedRatio = clampedHalfSpan / (0.5 * baseW)
        check(
            clampedHalfSpan <= maxAllowed && uncappedHalfSpan > maxAllowed * 4.0,
            String(format: "170-deg hairpin miter clamped to %.2fx vs uncapped %.2fx spike", clampedRatio, spikeRatio)
        )
    }

    // Check 9: View-parallel tangent uses stable fallback with zero NaNs
    do {
        let trail = TrailRibbon(config: TrailConfig(
            capacity: 8, minSegmentDistance: 0.05, baseWidth: 0.4, tailWidthRatio: 1.0
        ))
        // Trail moves directly along +Z towards camera at (0, 0, 10)
        for i in 0..<5 {
            trail.emit(position: SIMD3<Float>(0, 0, Float(i) * 0.5))
        }
        let mesh = trail.buildMesh(cameraPosition: SIMD3<Float>(0, 0, 10))
        let noNaNs = mesh.vertices.allSatisfy {
            !$0.position.x.isNaN && !$0.position.y.isNaN && !$0.position.z.isNaN &&
            $0.position.x.isFinite && $0.position.y.isFinite && $0.position.z.isFinite
        }
        let widthsOK = (0..<5).allSatisfy {
            abs(simd_distance(mesh.vertices[$0 * 2].position, mesh.vertices[$0 * 2 + 1].position) - 0.4) < 1e-4
        }
        check(
            noNaNs && widthsOK,
            "view-parallel tangent uses stable fallback with zero NaNs and exact width"
        )
    }

    // Check 10: Consistent camera-facing winding order across entire strip
    do {
        let trail = TrailRibbon(config: TrailConfig(
            capacity: 32, minSegmentDistance: 0.05, baseWidth: 0.3, tailWidthRatio: 0.2
        ))
        for i in 0..<16 {
            let t = Float(i) * 0.25
            trail.emit(position: SIMD3<Float>(cos(t) * 2.0, sin(t) * 2.0, 0))
        }
        let mesh = trail.buildMesh(cameraPosition: camera)
        var allFacingCamera = true
        for tri in 0..<mesh.triangleCount {
            let a = mesh.vertices[Int(mesh.indices[tri * 3])].position
            let b = mesh.vertices[Int(mesh.indices[tri * 3 + 1])].position
            let c = mesh.vertices[Int(mesh.indices[tri * 3 + 2])].position
            let normal = simd_cross(b - a, c - a)
            let center = (a + b + c) / 3.0
            let toCam = camera - center
            if simd_dot(normal, toCam) <= 0 {
                allFacingCamera = false
                break
            }
        }
        check(allFacingCamera && mesh.triangleCount == 30, "winding order is consistently camera-facing across all 30 triangles")
    }

    // Check 11: Ring buffer capacity cap keeps newest points on overflow
    do {
        let cap = 6
        let trail = TrailRibbon(config: TrailConfig(capacity: cap, minSegmentDistance: 0.05, maxLifetime: 10.0))
        for i in 0..<20 {
            trail.emit(position: SIMD3<Float>(Float(i), 0, 0))
        }
        let firstX = trail.point(at: 0).position.x
        let lastX = trail.point(at: trail.count - 1).position.x
        check(
            trail.count == cap && firstX == 14.0 && lastX == 19.0,
            "ring overflow retains newest \(cap) points (x=\(Int(firstX))..\(Int(lastX)))"
        )
    }

    // Check 12: Determinism across independent runs
    do {
        func runOnce() -> RibbonMesh {
            let trail = TrailRibbon(config: TrailConfig(capacity: 24, minSegmentDistance: 0.04))
            for i in 0..<18 {
                let t = Float(i) * 0.18
                trail.step(dt: 0.016)
                trail.emit(position: SIMD3<Float>(cos(t), sin(t * 1.3), t * 0.2))
            }
            return trail.buildMesh(cameraPosition: SIMD3<Float>(0, 2, 8))
        }
        let m1 = runOnce()
        let m2 = runOnce()
        let sameVerts = m1.vertices.count == m2.vertices.count && zip(m1.vertices, m2.vertices).allSatisfy {
            $0.position == $1.position && $0.uv == $1.uv && $0.alpha == $1.alpha
        }
        let sameIdx = m1.indices == m2.indices
        check(sameVerts && sameIdx, "determinism: identical inputs produce bit-identical ribbon mesh")
    }

    // Benchmark: 1,000 rebuilds of a 64-point trail (reusing output buffer, zero allocations)
    do {
        let trail = TrailRibbon(config: TrailConfig(capacity: 64, minSegmentDistance: 0.01, maxLifetime: 10.0))
        for i in 0..<64 {
            let t = Float(i) * 0.1
            trail.emit(position: SIMD3<Float>(cos(t) * 3.0, sin(t) * 3.0, Float(i) * 0.05))
        }
        var mesh = RibbonMesh()
        mesh.vertices.reserveCapacity(128)
        mesh.indices.reserveCapacity(378)

        let iterations = 2000
        let t0 = Date()
        var checksum: Float = 0
        for k in 0..<iterations {
            trail.emit(position: SIMD3<Float>(Float(k) * 0.02, sin(Float(k) * 0.1), 0))
            trail.buildMesh(cameraPosition: camera, into: &mesh)
            checksum += mesh.vertices[0].position.x
        }
        let elapsedMs = Date().timeIntervalSince(t0) * 1000.0
        let usPerTrail = (elapsedMs * 1000.0) / Double(iterations)
        print(String(format: "[BENCH] 64-pt trail rebuild x%d: %.2f ms total (%.2f us/trail, checksum=%.2f)",
                     iterations, elapsedMs, usPerTrail, checksum))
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
