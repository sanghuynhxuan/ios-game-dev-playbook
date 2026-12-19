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

func maxMatrixDiff(_ a: simd_float4x4, _ b: simd_float4x4) -> Float {
    var m: Float = 0.0
    for c in 0..<4 {
        let diff = simd_abs(a[c] - b[c])
        m = max(m, max(max(diff.x, diff.y), max(diff.z, diff.w)))
    }
    return m
}

/// Deterministic SplitMix64 PRNG for benchmark mesh generation.
struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { self.state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func nextFloat() -> Float {
        Float(next() >> 40) / Float(1 << 24)
    }
}

/// Builds a 4-joint arm hierarchy: Shoulder(0) -> Elbow(1) -> Wrist(2) -> HandTip(3).
func makeArmSkeleton() -> Skeleton {
    let joints = [
        Joint(name: "Shoulder", parentIndex: -1, bindLocal: JointTransform(translation: SIMD3<Float>(0.0, 0.0, 0.0))),
        Joint(name: "Elbow",    parentIndex: 0,  bindLocal: JointTransform(translation: SIMD3<Float>(1.0, 0.0, 0.0))),
        Joint(name: "Wrist",    parentIndex: 1,  bindLocal: JointTransform(translation: SIMD3<Float>(0.9, 0.0, 0.0))),
        Joint(name: "HandTip",  parentIndex: 2,  bindLocal: JointTransform(translation: SIMD3<Float>(0.35, 0.0, 0.0))),
    ]
    return Skeleton(joints: joints)
}

/// Builds a 2D sleeve mesh (top and bottom contours) along the bind-pose arm from x = 0.0 to x = 2.25.
func makeArmSleeveMesh(samples: Int = 37) -> (top: [SkinnedVertex], bottom: [SkinnedVertex]) {
    var top: [SkinnedVertex] = []
    var bottom: [SkinnedVertex] = []
    let totalLen: Float = 2.25

    for i in 0..<samples {
        let u = Float(i) / Float(samples - 1)
        let x = u * totalLen
        // Slight taper from shoulder (0.19) to hand tip (0.06)
        let halfH: Float = 0.19 - 0.13 * u

        // Smooth blend band around elbow (x in [0.72, 1.28]) and wrist (x in [1.72, 2.04])
        var w0: Float = 0
        var w1: Float = 0
        var w2: Float = 0
        if x < 0.72 {
            w0 = 1.0
        } else if x <= 1.28 {
            let t = (x - 0.72) / (1.28 - 0.72)
            // Smoothstep for natural elbow sleeve deformation
            let s = t * t * (3.0 - 2.0 * t)
            w0 = 1.0 - s
            w1 = s
        } else if x < 1.72 {
            w1 = 1.0
        } else if x <= 2.04 {
            let t = (x - 1.72) / (2.04 - 1.72)
            let s = t * t * (3.0 - 2.0 * t)
            w1 = 1.0 - s
            w2 = s
        } else {
            w2 = 1.0
        }

        let idx = SIMD4<UInt16>(0, 1, 2, 3)
        let wts = SIMD4<Float>(w0, w1, w2, 0.0)
        top.append(SkinnedVertex(
            position: SIMD3<Float>(x, halfH, 0.0),
            normal: SIMD3<Float>(0.0, 1.0, 0.0),
            jointIndices: idx,
            weights: wts
        ))
        bottom.append(SkinnedVertex(
            position: SIMD3<Float>(x, -halfH, 0.0),
            normal: SIMD3<Float>(0.0, -1.0, 0.0),
            jointIndices: idx,
            weights: wts
        ))
    }
    return (top, bottom)
}

func makePose(skeleton: Skeleton, shoulderDeg: Float, elbowDeg: Float, wristDeg: Float) -> SkeletonPose {
    var pose = skeleton.bindPose
    let d2r = Float.pi / 180.0
    pose.locals[0].rotation = simd_quatf(angle: shoulderDeg * d2r, axis: SIMD3<Float>(0, 0, 1))
    pose.locals[1].rotation = simd_quatf(angle: elbowDeg * d2r, axis: SIMD3<Float>(0, 0, 1))
    pose.locals[2].rotation = simd_quatf(angle: wristDeg * d2r, axis: SIMD3<Float>(0, 0, 1))
    return pose
}

func jointPositions(world: [simd_float4x4]) -> [[Float]] {
    world.map { [Float($0.columns.3.x), Float($0.columns.3.y)] }
}

func dumpVisualData() {
    let skel = makeArmSkeleton()
    let (topBind, botBind) = makeArmSleeveMesh(samples: 37)

    // Panel 1: Bind pose vs 75 deg elbow bend (with slight 12 deg shoulder lift and 10 deg wrist curl)
    let bindWorld = skel.evaluateWorldMatrices(pose: skel.bindPose)
    let bentPose = makePose(skeleton: skel, shoulderDeg: 10.0, elbowDeg: 75.0, wristDeg: 12.0)
    let bentWorld = skel.evaluateWorldMatrices(pose: bentPose)
    let bentPalette = skel.buildSkinPalette(pose: bentPose)

    var topDef: [DeformedVertex] = []
    var botDef: [DeformedVertex] = []
    LBSDeformer.deformMesh(topBind, palette: bentPalette, into: &topDef)
    LBSDeformer.deformMesh(botBind, palette: bentPalette, into: &botDef)

    // Panel 2: Crossfade between Idle clip and Overhead Swing clip at t = 0.0, 0.33, 0.67, 1.0
    let idlePose = makePose(skeleton: skel, shoulderDeg: -55.0, elbowDeg: 20.0, wristDeg: 5.0)
    let swingPose = makePose(skeleton: skel, shoulderDeg: 70.0, elbowDeg: 55.0, wristDeg: -15.0)
    let clipIdle = AnimationClip(name: "Idle", duration: 1.0, keyframes: [AnimationKeyframe(time: 0.0, pose: idlePose)])
    let clipSwing = AnimationClip(name: "Swing", duration: 1.0, keyframes: [AnimationKeyframe(time: 0.0, pose: swingPose)])

    let blendTs: [Float] = [0.0, 1.0 / 3.0, 2.0 / 3.0, 1.0]
    var blends: [[String: Any]] = []
    for t in blendTs {
        let p = skel.crossfadeClips(clipA: clipIdle, timeA: 0.0, clipB: clipSwing, timeB: 0.0, alpha: t)
        let w = skel.evaluateWorldMatrices(pose: p)
        blends.append([
            "t": Double(t),
            "joints": jointPositions(world: w)
        ])
    }

    // Dense tip trajectory across t in [0, 1]
    var tipArc: [[Float]] = []
    for i in 0...40 {
        let t = Float(i) / 40.0
        let p = skel.crossfadeClips(clipA: clipIdle, timeA: 0.0, clipB: clipSwing, timeB: 0.0, alpha: t)
        let w = skel.evaluateWorldMatrices(pose: p)
        let tip = w[3].columns.3
        tipArc.append([tip.x, tip.y])
    }

    let payload: [String: Any] = [
        "bindJoints": jointPositions(world: bindWorld),
        "bentJoints": jointPositions(world: bentWorld),
        "bindTop": topBind.map { [$0.position.x, $0.position.y] },
        "bindBottom": botBind.map { [$0.position.x, $0.position.y] },
        "bentTop": topDef.map { [$0.position.x, $0.position.y] },
        "bentBottom": botDef.map { [$0.position.x, $0.position.y] },
        "elbowWeights": topBind.map { Double($0.weights.y) },
        "blends": blends,
        "tipArc": tipArc
    ]

    let data = try! JSONSerialization.data(withJSONObject: payload, options: [])
    print(String(data: data, encoding: .utf8)!)
}

func runTests() {
    print("Skeletal Skinning & Blending Tests")
    let skel = makeArmSkeleton()
    let (topMesh, botMesh) = makeArmSleeveMesh(samples: 37)
    let allVerts = topMesh + botMesh

    // 1. Bind pose produces identity skin palette (world * invBind == I within 1e-5)
    let bindPalette = skel.buildSkinPalette(pose: skel.bindPose)
    var maxIdErr: Float = 0.0
    for m in bindPalette {
        maxIdErr = max(maxIdErr, maxMatrixDiff(m, matrix_identity_float4x4))
    }
    check(maxIdErr < 1e-5, String(format: "bind pose palette equals identity (maxErr=%.2e)", maxIdErr))

    // 2. Bind-pose skinning leaves every vertex position & normal unchanged
    var bindOut: [DeformedVertex] = []
    LBSDeformer.deformMesh(allVerts, palette: bindPalette, into: &bindOut)
    var maxBindVertErr: Float = 0.0
    var maxBindNormErr: Float = 0.0
    for i in 0..<allVerts.count {
        maxBindVertErr = max(maxBindVertErr, simd_length(bindOut[i].position - allVerts[i].position))
        maxBindNormErr = max(maxBindNormErr, simd_length(bindOut[i].normal - allVerts[i].normal))
    }
    check(
        maxBindVertErr < 1e-5 && maxBindNormErr < 1e-5,
        String(format: "bind pose skinning preserves vertices (posErr=%.2e, normErr=%.2e)", maxBindVertErr, maxBindNormErr)
    )

    // 3. Rotating shoulder 90 deg rotates forearm and hand vertices rigidly around origin
    let rot90Pose = makePose(skeleton: skel, shoulderDeg: 90.0, elbowDeg: 0.0, wristDeg: 0.0)
    let rot90Palette = skel.buildSkinPalette(pose: rot90Pose)
    var rot90Out: [DeformedVertex] = []
    LBSDeformer.deformMesh(allVerts, palette: rot90Palette, into: &rot90Out)
    var maxRigidErr: Float = 0.0
    for i in 0..<allVerts.count {
        let p = allVerts[i].position
        // +90 deg around +Z maps (x, y, z) -> (-y, x, z)
        let expected = SIMD3<Float>(-p.y, p.x, p.z)
        maxRigidErr = max(maxRigidErr, simd_length(rot90Out[i].position - expected))
    }
    check(maxRigidErr < 1e-4, String(format: "90 deg shoulder rotation moves arm rigidly (maxErr=%.2e)", maxRigidErr))

    // 4. 50/50 split weights between shoulder and elbow produce exact midpoint deformation
    let elbowBentPose = makePose(skeleton: skel, shoulderDeg: 0.0, elbowDeg: 90.0, wristDeg: 0.0)
    let elbowPalette = skel.buildSkinPalette(pose: elbowBentPose)
    let vRigid0 = SkinnedVertex(position: SIMD3<Float>(1.0, 0.2, 0), normal: SIMD3<Float>(0, 1, 0),
                                jointIndices: SIMD4<UInt16>(0, 1, 0, 0), weights: SIMD4<Float>(1, 0, 0, 0))
    let vRigid1 = SkinnedVertex(position: SIMD3<Float>(1.0, 0.2, 0), normal: SIMD3<Float>(0, 1, 0),
                                jointIndices: SIMD4<UInt16>(0, 1, 0, 0), weights: SIMD4<Float>(0, 1, 0, 0))
    let vSplit  = SkinnedVertex(position: SIMD3<Float>(1.0, 0.2, 0), normal: SIMD3<Float>(0, 1, 0),
                                jointIndices: SIMD4<UInt16>(0, 1, 0, 0), weights: SIMD4<Float>(0.5, 0.5, 0, 0))
    let d0 = LBSDeformer.deformVertex(vRigid0, palette: elbowPalette)
    let d1 = LBSDeformer.deformVertex(vRigid1, palette: elbowPalette)
    let dMid = LBSDeformer.deformVertex(vSplit, palette: elbowPalette)
    let expectedMid = 0.5 * (d0.position + d1.position)
    let splitErr = simd_length(dMid.position - expectedMid)
    check(
        splitErr < 1e-5 && simd_length(d0.position - d1.position) > 0.1,
        String(format: "50/50 split weights produce exact LBS midpoint (err=%.2e)", splitErr)
    )

    // 5. Weight normalization prevents collapse/stretch when raw weights don't sum to 1 (and handles zero sum)
    let vUnnorm = SkinnedVertex(position: SIMD3<Float>(1.0, 0.2, 0), normal: SIMD3<Float>(0, 1, 0),
                                jointIndices: SIMD4<UInt16>(0, 1, 0, 0), weights: SIMD4<Float>(0.2, 0.2, 0, 0))
    let vOver   = SkinnedVertex(position: SIMD3<Float>(1.0, 0.2, 0), normal: SIMD3<Float>(0, 1, 0),
                                jointIndices: SIMD4<UInt16>(0, 1, 0, 0), weights: SIMD4<Float>(2.5, 2.5, 0, 0))
    let vZero   = SkinnedVertex(position: SIMD3<Float>(1.0, 0.2, 0), normal: SIMD3<Float>(0, 1, 0),
                                jointIndices: SIMD4<UInt16>(0, 1, 0, 0), weights: SIMD4<Float>(0, 0, 0, 0))
    let dUnnorm = LBSDeformer.deformVertex(vUnnorm, palette: elbowPalette)
    let dOver = LBSDeformer.deformVertex(vOver, palette: elbowPalette)
    let dZero = LBSDeformer.deformVertex(vZero, palette: elbowPalette)
    let normErr = max(simd_length(dUnnorm.position - dMid.position), simd_length(dOver.position - dMid.position))
    let zeroValid = !dZero.position.x.isNaN && simd_length(dZero.position - d0.position) < 1e-5
    check(
        normErr < 1e-5 && zeroValid,
        String(format: "weight normalization prevents collapse/stretch (err=%.2e, zeroFallback=ok)", normErr)
    )

    // 6. Inverse-transpose normal transform stays perpendicular to tangent under non-uniform scale
    var scaledPose = skel.bindPose
    scaledPose.locals[0].scale = SIMD3<Float>(2.0, 0.5, 1.0)
    let scaledPalette = skel.buildSkinPalette(pose: scaledPose)
    let slantN = simd_normalize(SIMD3<Float>(1.0, 1.0, 0.0))
    let slantT = simd_normalize(SIMD3<Float>(1.0, -1.0, 0.0)) // orthogonal to slantN
    let vSlant = SkinnedVertex(position: SIMD3<Float>(0.5, 0.5, 0), normal: slantN,
                               jointIndices: SIMD4<UInt16>(0, 0, 0, 0), weights: SIMD4<Float>(1, 0, 0, 0))
    let dSlant = LBSDeformer.deformVertex(vSlant, palette: scaledPalette)
    let deformedT = simd_normalize(SIMD3<Float>(slantT.x * 2.0, slantT.y * 0.5, 0.0))
    let orthoDot = abs(simd_dot(dSlant.normal, deformedT))
    check(orthoDot < 1e-5, String(format: "inverse-transpose normal stays orthogonal under non-uniform scale (dot=%.2e)", orthoDot))

    // 7. Clip crossfade t=0 equals clip A
    let idlePose = makePose(skeleton: skel, shoulderDeg: -50.0, elbowDeg: 25.0, wristDeg: 5.0)
    let swingPose = makePose(skeleton: skel, shoulderDeg: 65.0, elbowDeg: 60.0, wristDeg: -15.0)
    let clipA = AnimationClip(name: "Idle", duration: 1.0, keyframes: [AnimationKeyframe(time: 0.0, pose: idlePose)])
    let clipB = AnimationClip(name: "Swing", duration: 1.0, keyframes: [AnimationKeyframe(time: 0.0, pose: swingPose)])
    let fade0 = skel.crossfadeClips(clipA: clipA, timeA: 0.0, clipB: clipB, timeB: 0.0, alpha: 0.0)
    let errA = zip(skel.evaluateWorldMatrices(pose: fade0), skel.evaluateWorldMatrices(pose: idlePose))
        .map { maxMatrixDiff($0, $1) }.max() ?? 1.0
    check(errA < 1e-5, String(format: "crossfade t=0 matches clip A (maxErr=%.2e)", errA))

    // 8. Clip crossfade t=1 equals clip B
    let fade1 = skel.crossfadeClips(clipA: clipA, timeA: 0.0, clipB: clipB, timeB: 0.0, alpha: 1.0)
    let errB = zip(skel.evaluateWorldMatrices(pose: fade1), skel.evaluateWorldMatrices(pose: swingPose))
        .map { maxMatrixDiff($0, $1) }.max() ?? 1.0
    check(errB < 1e-5, String(format: "crossfade t=1 matches clip B (maxErr=%.2e)", errB))

    // 9. Crossfade t=0.5 takes shortest quaternion arc across opposite signs without 360-deg flip
    let qA = simd_quatf(angle: 10.0 * Float.pi / 180.0, axis: SIMD3<Float>(0, 0, 1))
    let qBPos = simd_quatf(angle: 30.0 * Float.pi / 180.0, axis: SIMD3<Float>(0, 0, 1))
    let qBNeg = simd_quatf(vector: -qBPos.vector) // same orientation, opposite hemisphere (dot < 0)
    let tA = JointTransform(translation: .zero, rotation: qA)
    let tB = JointTransform(translation: .zero, rotation: qBNeg)
    let tMid = JointTransform.blend(tA, tB, t: 0.5)
    let expectedQ = simd_quatf(angle: 20.0 * Float.pi / 180.0, axis: SIMD3<Float>(0, 0, 1))
    let dotAlign = abs(simd_dot(tMid.rotation.vector, expectedQ.vector))
    check(
        simd_dot(qA.vector, qBNeg.vector) < 0.0 && dotAlign > 0.99999,
        String(format: "shortest-arc slerp avoids flip across negative-dot quaternions (dot=%.6f)", dotAlign)
    )

    // 10. Chained hierarchy propagation matches analytic end-effector tip coordinates
    let chainPose = makePose(skeleton: skel, shoulderDeg: 30.0, elbowDeg: 60.0, wristDeg: 0.0)
    let chainWorld = skel.evaluateWorldMatrices(pose: chainPose)
    let tip = SIMD3<Float>(chainWorld[3].columns.3.x, chainWorld[3].columns.3.y, chainWorld[3].columns.3.z)
    // Upper arm (1.0) at 30 deg + forearm+hand (0.9 + 0.35 = 1.25) at 90 deg
    let expectedTip = SIMD3<Float>(cos(Float.pi / 6.0) * 1.0, sin(Float.pi / 6.0) * 1.0 + 1.25, 0.0)
    let tipErr = simd_length(tip - expectedTip)
    check(tipErr < 1e-5, String(format: "chained FK hierarchy tip matches analytic position (err=%.2e)", tipErr))

    // 11. Throughput benchmark: 2,000 skinned vertices x 500 frames (1,000,000 vertex evaluations)
    var rng = SplitMix64(seed: 0x51C0FFEE)
    var benchVerts: [SkinnedVertex] = []
    benchVerts.reserveCapacity(2000)
    for _ in 0..<2000 {
        let p = SIMD3<Float>(rng.nextFloat() * 2.25, (rng.nextFloat() - 0.5) * 0.3, (rng.nextFloat() - 0.5) * 0.3)
        let n = simd_normalize(SIMD3<Float>(rng.nextFloat() - 0.5, rng.nextFloat() + 0.1, rng.nextFloat() - 0.5))
        let w = SIMD4<Float>(rng.nextFloat(), rng.nextFloat(), rng.nextFloat(), rng.nextFloat())
        benchVerts.append(SkinnedVertex(position: p, normal: n, jointIndices: SIMD4<UInt16>(0, 1, 2, 3), weights: w))
    }
    var benchOut: [DeformedVertex] = []
    let frames = 500
    let t0 = DispatchTime.now().uptimeNanoseconds
    var checksum: Float = 0.0
    for f in 0..<frames {
        let alpha = Float(f) / Float(frames - 1)
        let pose = skel.crossfadeClips(clipA: clipA, timeA: 0, clipB: clipB, timeB: 0, alpha: alpha)
        let pal = skel.buildSkinPalette(pose: pose)
        LBSDeformer.deformMesh(benchVerts, palette: pal, into: &benchOut)
        checksum += benchOut[f % benchOut.count].position.x
    }
    let elapsedNs = DispatchTime.now().uptimeNanoseconds - t0
    let elapsedSec = Double(elapsedNs) / 1e9
    let usPerFrame = (elapsedSec * 1e6) / Double(frames)
    let mVertsPerSec = Double(frames * benchVerts.count) / (elapsedSec * 1e6)
    check(
        !checksum.isNaN && usPerFrame > 0.0,
        String(format: "benchmark 2k verts x 500 frames: %.1f us/frame (%.1f M verts/s, checksum=%.2f)", usPerFrame, mVertsPerSec, checksum)
    )

    // 12. Determinism: identical crossfade + skinning pass yields bit-identical output
    let detPose1 = skel.crossfadeClips(clipA: clipA, timeA: 0.25, clipB: clipB, timeB: 0.75, alpha: 0.42)
    let detPose2 = skel.crossfadeClips(clipA: clipA, timeA: 0.25, clipB: clipB, timeB: 0.75, alpha: 0.42)
    var out1: [DeformedVertex] = []
    var out2: [DeformedVertex] = []
    LBSDeformer.deformMesh(allVerts, palette: skel.buildSkinPalette(pose: detPose1), into: &out1)
    LBSDeformer.deformMesh(allVerts, palette: skel.buildSkinPalette(pose: detPose2), into: &out2)
    var bitIdentical = (out1.count == out2.count)
    for i in 0..<out1.count where bitIdentical {
        if out1[i].position.x.bitPattern != out2[i].position.x.bitPattern ||
           out1[i].position.y.bitPattern != out2[i].position.y.bitPattern ||
           out1[i].normal.x.bitPattern != out2[i].normal.x.bitPattern {
            bitIdentical = false
        }
    }
    check(bitIdentical, "determinism: repeated skinning passes are bit-identical")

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
