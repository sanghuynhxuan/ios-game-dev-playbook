import Foundation
import simd

let engine = SpatialAudioEngine()

if CommandLine.arguments.contains("--dump") {
    let refD: Float = 2.0
    let maxD: Float = 30.0

    var dists: [Double] = []
    var gInv: [Double] = []
    var gLin: [Double] = []
    var gExp: [Double] = []

    for i in 0...140 {
        let d = Float(i) * 0.25 // 0.0 to 35.0 m
        dists.append(Double(d))
        gInv.append(Double(engine.distanceAttenuation(distance: d, model: .inverseClamped, refDistance: refD, maxDistance: maxD, rolloffFactor: 1.0)))
        gLin.append(Double(engine.distanceAttenuation(distance: d, model: .linear, refDistance: refD, maxDistance: maxD, rolloffFactor: 1.0)))
        gExp.append(Double(engine.distanceAttenuation(distance: d, model: .exponential, refDistance: refD, maxDistance: maxD, rolloffFactor: 1.5)))
    }

    // Azimuth sweep (-180 to +180 deg) around listener at origin facing -Z
    let listener = AudioListener(position: .zero, forward: SIMD3<Float>(0, 0, -1), up: SIMD3<Float>(0, 1, 0))
    var azDegs: [Double] = []
    var panL: [Double] = []
    var panR: [Double] = []
    var powerSum: [Double] = []
    var conePolar: [Double] = []

    let demoCone = SoundCone(direction: SIMD3<Float>(0, 0, -1), innerAngleDeg: 60.0, outerAngleDeg: 140.0, outerGain: 0.20)

    for deg in stride(from: -180, through: 180, by: 2) {
        let rad = Float(deg) * Float.pi / 180.0
        // Position at radius 5 m at azimuth deg (0 = ahead -Z, +90 = right +X, -90 = left -X)
        let pos = SIMD3<Float>(sin(rad) * 5.0, 0.0, -cos(rad) * 5.0)
        let src = SpatialAudioSource(id: "az", position: pos, refDistance: 5.0)
        let res = engine.evaluate(source: src, listener: listener)
        azDegs.append(Double(deg))
        panL.append(Double(res.panLeft))
        panR.append(Double(res.panRight))
        powerSum.append(Double(res.panLeft * res.panLeft + res.panRight * res.panRight))

        // Cone attenuation evaluated around source at origin emitting toward -Z
        let cg = engine.coneAttenuation(sourcePosition: .zero, listenerPosition: pos, cone: demoCone)
        conePolar.append(Double(cg))
    }

    let payload: [String: Any] = [
        "ref_distance": Double(refD),
        "max_distance": Double(maxD),
        "distances": dists,
        "inverse": gInv,
        "linear": gLin,
        "exponential": gExp,
        "azimuth_deg": azDegs,
        "pan_left": panL,
        "pan_right": panR,
        "power_sum": powerSum,
        "cone_inner_deg": Double(demoCone.innerAngleDeg),
        "cone_outer_deg": Double(demoCone.outerAngleDeg),
        "cone_outer_gain": Double(demoCone.outerGain),
        "cone_polar": conePolar,
    ]
    let data = try! JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    print(String(data: data, encoding: .utf8)!)
    exit(0)
}

var passedChecks = 0
var failedChecks = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        passedChecks += 1
        print("  [PASS] \(message)")
    } else {
        failedChecks += 1
        print("  [FAIL] \(message)")
    }
}

print("=== spatial-audio-3d-panning checks ===")

let defaultListener = AudioListener(
    position: SIMD3<Float>(0, 0, 0),
    forward: SIMD3<Float>(0, 0, -1),
    up: SIMD3<Float>(0, 1, 0)
)

// 1. Source directly ahead gives equal L/R gain 0.7071 each, L^2 + R^2 == 1
let aheadSrc = SpatialAudioSource(id: "ahead", position: SIMD3<Float>(0, 0, -5), refDistance: 5.0)
let aheadRes = engine.evaluate(source: aheadSrc, listener: defaultListener)
let expectedCenter = Float(sqrt(0.5))
check(
    abs(aheadRes.panLeft - expectedCenter) < 1e-4 &&
    abs(aheadRes.panRight - expectedCenter) < 1e-4 &&
    abs((aheadRes.panLeft * aheadRes.panLeft + aheadRes.panRight * aheadRes.panRight) - 1.0) < 1e-5,
    String(format: "source directly ahead gives equal L/R gain (%.4f, %.4f) with L^2+R^2==1", aheadRes.panLeft, aheadRes.panRight)
)

// 2. Source directly right gives R > L with L^2 + R^2 == 1
let rightSrc = SpatialAudioSource(id: "right", position: SIMD3<Float>(5, 0, 0), refDistance: 5.0)
let rightRes = engine.evaluate(source: rightSrc, listener: defaultListener)
check(
    rightRes.panRight > rightRes.panLeft &&
    abs(rightRes.panRight - 1.0) < 1e-5 &&
    abs(rightRes.panLeft) < 1e-5 &&
    abs((rightRes.panLeft * rightRes.panLeft + rightRes.panRight * rightRes.panRight) - 1.0) < 1e-5,
    "source directly right gives R=1.0, L=0.0 with L^2+R^2==1"
)

// 3. Source directly left mirrors right symmetrically
let leftSrc = SpatialAudioSource(id: "left", position: SIMD3<Float>(-5, 0, 0), refDistance: 5.0)
let leftRes = engine.evaluate(source: leftSrc, listener: defaultListener)
check(
    abs(leftRes.panLeft - rightRes.panRight) < 1e-5 &&
    abs(leftRes.panRight - rightRes.panLeft) < 1e-5,
    "source directly left mirrors right symmetrically (L=1.0, R=0.0)"
)

// 4. Rotated listener (facing +X, up +Y) maps source at (0, 0, +5) to right ear
let rotatedListener = AudioListener(position: .zero, forward: SIMD3<Float>(1, 0, 0), up: SIMD3<Float>(0, 1, 0))
let southSrc = SpatialAudioSource(id: "south", position: SIMD3<Float>(0, 0, 5), refDistance: 5.0)
let rotRes = engine.evaluate(source: southSrc, listener: rotatedListener)
check(
    abs(rotRes.panRight - 1.0) < 1e-5 && abs(rotRes.panLeft) < 1e-5,
    "rotated listener facing +X hears source at +Z cleanly in right ear (R=1.0)"
)

// 5. Near-field mono spread softens hard pan inside spread radius while keeping constant power
let nearRightSrc = SpatialAudioSource(id: "near", position: SIMD3<Float>(0.25, 0, 0), refDistance: 1.0, monoSpreadRadius: 1.0)
let nearRes = engine.evaluate(source: nearRightSrc, listener: defaultListener)
check(
    nearRes.pan > 0.24 && nearRes.pan < 0.26 &&
    nearRes.panLeft > 0.5 && nearRes.panRight > nearRes.panLeft &&
    abs((nearRes.panLeft * nearRes.panLeft + nearRes.panRight * nearRes.panRight) - 1.0) < 1e-5,
    String(format: "near-field mono spread at 0.25 m/1.0 m narrows pan to %.2f (L=%.3f, R=%.3f, constant power)", nearRes.pan, nearRes.panLeft, nearRes.panRight)
)

// 6. Inverse-clamped rolloff halves amplitude at 2 * refDistance and clamps at refDistance
let invAtHalfRef = engine.distanceAttenuation(distance: 1.0, model: .inverseClamped, refDistance: 2.0, maxDistance: 30.0)
let invAtRef = engine.distanceAttenuation(distance: 2.0, model: .inverseClamped, refDistance: 2.0, maxDistance: 30.0)
let invAt2Ref = engine.distanceAttenuation(distance: 4.0, model: .inverseClamped, refDistance: 2.0, maxDistance: 30.0)
check(
    abs(invAtHalfRef - 1.0) < 1e-6 &&
    abs(invAtRef - 1.0) < 1e-6 &&
    abs(invAt2Ref - 0.5) < 1e-6,
    "inverse rolloff clamps to 1.0 at/inside refDistance (2 m) and halves to 0.5 at 2*refDistance (4 m)"
)

// 7. Linear rolloff hits exact 1.0 at refDistance, 0.5 at midpoint, and exact 0.0 at/beyond maxDistance
let linRef = engine.distanceAttenuation(distance: 2.0, model: .linear, refDistance: 2.0, maxDistance: 30.0)
let linMid = engine.distanceAttenuation(distance: 16.0, model: .linear, refDistance: 2.0, maxDistance: 30.0)
let linMax = engine.distanceAttenuation(distance: 30.0, model: .linear, refDistance: 2.0, maxDistance: 30.0)
let linFar = engine.distanceAttenuation(distance: 50.0, model: .linear, refDistance: 2.0, maxDistance: 30.0)
check(
    abs(linRef - 1.0) < 1e-6 &&
    abs(linMid - 0.5) < 1e-6 &&
    linMax == 0.0 && linFar == 0.0,
    "linear rolloff equals 1.0 at ref (2 m), 0.5 at mid (16 m), and exact 0.0 at/beyond max (30 m)"
)

// 8. Exponential rolloff obeys (d/ref)^(-rolloffFactor)
let expAt2Ref = engine.distanceAttenuation(distance: 4.0, model: .exponential, refDistance: 2.0, maxDistance: 30.0, rolloffFactor: 2.0)
let expAt4Ref = engine.distanceAttenuation(distance: 8.0, model: .exponential, refDistance: 2.0, maxDistance: 30.0, rolloffFactor: 2.0)
check(
    abs(expAt2Ref - 0.25) < 1e-6 && abs(expAt4Ref - 0.0625) < 1e-6,
    "exponential rolloff (factor=2) equals 0.25 at 2*ref and 0.0625 at 4*ref"
)

// 9. Directional sound cone gives 1.0 inside inner cone, smooth transition, and outerGain outside outer cone
let speakerCone = SoundCone(direction: SIMD3<Float>(0, 0, 1), innerAngleDeg: 60.0, outerAngleDeg: 140.0, outerGain: 0.2)
let coneInside = engine.coneAttenuation(sourcePosition: .zero, listenerPosition: SIMD3<Float>(0.2, 0, 5.0), cone: speakerCone)
// 50 deg off-axis sits midway between innerHalf=30 deg and outerHalf=70 deg -> expected 0.60
let rad50 = Float(50.0 * Double.pi / 180.0)
let coneMid = engine.coneAttenuation(sourcePosition: .zero, listenerPosition: SIMD3<Float>(sin(rad50) * 5.0, 0, cos(rad50) * 5.0), cone: speakerCone)
let coneBehind = engine.coneAttenuation(sourcePosition: .zero, listenerPosition: SIMD3<Float>(0, 0, -5.0), cone: speakerCone)
check(
    abs(coneInside - 1.0) < 1e-6 &&
    abs(coneMid - 0.6) < 1e-4 &&
    abs(coneBehind - 0.2) < 1e-6,
    String(format: "directional cone returns 1.0 inside, %.2f midway (50 deg), and 0.20 outside outer cone", coneMid)
)

// 10. Approaching source raises Doppler pitch > 1.0 while receding lowers < 1.0
let approachPitch = engine.dopplerPitch(
    listenerPosition: .zero, listenerVelocity: .zero,
    sourcePosition: SIMD3<Float>(0, 0, -20), sourceVelocity: SIMD3<Float>(0, 0, 34.3) // moving toward origin (+Z)
)
let recedePitch = engine.dopplerPitch(
    listenerPosition: .zero, listenerVelocity: .zero,
    sourcePosition: SIMD3<Float>(0, 0, -20), sourceVelocity: SIMD3<Float>(0, 0, -34.3) // moving away (-Z)
)
check(
    approachPitch > 1.10 && approachPitch < 1.12 &&
    recedePitch > 0.90 && recedePitch < 0.92,
    String(format: "Doppler pitch shifts up on approach (%.4f > 1.0) and down on recession (%.4f < 1.0)", approachPitch, recedePitch)
)

// 11. Supersonic Mach-1+ approach clamps cleanly to maxPitch (2.0) without NaN/Inf
let mach1Pitch = engine.dopplerPitch(
    listenerPosition: .zero, listenerVelocity: .zero,
    sourcePosition: SIMD3<Float>(0, 0, -20), sourceVelocity: SIMD3<Float>(0, 0, 343.0) // exact Mach 1 approach
)
let mach15Pitch = engine.dopplerPitch(
    listenerPosition: .zero, listenerVelocity: .zero,
    sourcePosition: SIMD3<Float>(0, 0, -20), sourceVelocity: SIMD3<Float>(0, 0, 500.0) // supersonic approach
)
let extremeRecede = engine.dopplerPitch(
    listenerPosition: .zero, listenerVelocity: .zero,
    sourcePosition: SIMD3<Float>(0, 0, -20), sourceVelocity: SIMD3<Float>(0, 0, -600.0)
)
check(
    mach1Pitch.isFinite && mach1Pitch == 2.0 &&
    mach15Pitch.isFinite && mach15Pitch == 2.0 &&
    extremeRecede.isFinite && extremeRecede == 0.5,
    "Mach-1 and supersonic approach clamp cleanly to 2.0 (and extreme recession to 0.5) with zero NaN/Inf"
)

// 12. Voice culler picks top-N highest-priority/loudest audible voices and drops inaudible far voices
let voicePool: [SpatialAudioSource] = [
    SpatialAudioSource(id: "boss_roar", position: SIMD3<Float>(0, 0, -18), baseGain: 1.0, priority: 2, rolloffModel: .inverseClamped, refDistance: 2.0),
    SpatialAudioSource(id: "footstep_near", position: SIMD3<Float>(1.5, 0, -1.5), baseGain: 1.0, priority: 0, rolloffModel: .inverseClamped, refDistance: 2.0),
    SpatialAudioSource(id: "footstep_mid", position: SIMD3<Float>(0, 0, -8), baseGain: 1.0, priority: 0, rolloffModel: .inverseClamped, refDistance: 2.0),
    SpatialAudioSource(id: "ui_alert", position: SIMD3<Float>(0, 0, -4), baseGain: 0.9, priority: 1, rolloffModel: .inverseClamped, refDistance: 2.0),
    SpatialAudioSource(id: "inaudible_far", position: SIMD3<Float>(0, 0, -45), baseGain: 1.0, priority: 3, rolloffModel: .linear, refDistance: 2.0, maxDistance: 30.0),
]
let selectedVoices = engine.cullVoices(sources: voicePool, listener: defaultListener, maxVoices: 3, audibleThreshold: 0.005)
let selectedIDs = selectedVoices.map { $0.sourceID }
check(
    selectedIDs == ["boss_roar", "ui_alert", "footstep_near"] &&
    !selectedIDs.contains("inaudible_far"),
    "voice culler selects top-3 by priority+loudness (\(selectedIDs.joined(separator: ", "))) and drops inaudible far source"
)

// 13. Determinism across 50 randomized 3D sources
func runRandomizedCull(seed: UInt64) -> [SpatialEvalResult] {
    var rng = SplitMix64(seed: seed)
    var srcs: [SpatialAudioSource] = []
    for i in 0..<50 {
        let pos = SIMD3<Float>(rng.nextFloat(in: -35...35), rng.nextFloat(in: -5...5), rng.nextFloat(in: -35...35))
        let vel = SIMD3<Float>(rng.nextFloat(in: -40...40), 0, rng.nextFloat(in: -40...40))
        let prio = rng.nextInt(in: 0...2)
        srcs.append(SpatialAudioSource(
            id: String(format: "s%02d", i),
            position: pos,
            velocity: vel,
            baseGain: rng.nextFloat(in: 0.3...1.0),
            priority: prio,
            rolloffModel: i % 3 == 0 ? .linear : .inverseClamped,
            refDistance: 2.0,
            maxDistance: 30.0
        ))
    }
    return engine.cullVoices(sources: srcs, listener: defaultListener, maxVoices: 16)
}
let cullA = runRandomizedCull(seed: 2026)
let cullB = runRandomizedCull(seed: 2026)
check(
    cullA == cullB && cullA.count == 16,
    "voice culling and spatial math across 50 randomized 3D sources is strictly deterministic"
)

// Micro-benchmark: evaluate & cull 64 3D sources x 1000 frames (64,000 voice evals)
var benchRng = SplitMix64(seed: 99)
let benchSources: [SpatialAudioSource] = (0..<64).map { i in
    SpatialAudioSource(
        id: "v\(i)",
        position: SIMD3<Float>(benchRng.nextFloat(in: -25...25), benchRng.nextFloat(in: -4...4), benchRng.nextFloat(in: -25...25)),
        velocity: SIMD3<Float>(benchRng.nextFloat(in: -15...15), 0, benchRng.nextFloat(in: -15...15)),
        baseGain: 0.8,
        priority: i % 3,
        rolloffModel: .inverseClamped,
        refDistance: 2.0,
        maxDistance: 30.0,
        cone: SoundCone(direction: SIMD3<Float>(0, 0, 1))
    )
}
let t0 = ProcessInfo.processInfo.systemUptime
var activeSum = 0
for _ in 0..<1000 {
    activeSum += engine.cullVoices(sources: benchSources, listener: defaultListener, maxVoices: 16).count
}
let elapsedMs = (ProcessInfo.processInfo.systemUptime - t0) * 1000.0

print("\n--- Measured Spatial Audio Metrics (Apple Silicon laptop class) ---")
print(String(format: "Inverse @4m=%.3f, @16m=%.3f | Linear @16m=%.3f, @30m=%.3f | Exp(1.5) @16m=%.3f",
             invAt2Ref,
             engine.distanceAttenuation(distance: 16.0, model: .inverseClamped, refDistance: 2.0, maxDistance: 30.0),
             linMid, linMax,
             engine.distanceAttenuation(distance: 16.0, model: .exponential, refDistance: 2.0, maxDistance: 30.0, rolloffFactor: 1.5)))
print(String(format: "Doppler +/-34.3 m/s (0.1 Mach): approach=%.4fx, recede=%.4fx | Mach 1 clamp=%.1fx",
             approachPitch, recedePitch, mach1Pitch))
print(String(format: "Cull 64 voices -> top 16 (1000 frames, %d kept): %.2f ms total (%.3f ms/frame)",
             activeSum, elapsedMs, elapsedMs / 1000.0))

if failedChecks > 0 {
    print("FAILED: \(failedChecks) check(s)")
    exit(1)
}
print("all checks PASS")
