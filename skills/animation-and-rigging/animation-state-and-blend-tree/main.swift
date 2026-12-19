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

func makeLocomotionTree() -> BlendTree1D {
    BlendTree1D(clips: [
        BlendClip1D(name: "Idle", threshold: 0.0, cycleDuration: 1.40),
        BlendClip1D(name: "Walk", threshold: 2.0, cycleDuration: 0.90),
        BlendClip1D(name: "Run",  threshold: 6.0, cycleDuration: 0.58),
    ])
}

func dumpVisualData() {
    let tree = makeLocomotionTree()

    // Panel 1: Speed sweep [0.0 .. 7.5 m/s] -> Idle/Walk/Run weights & synchronized cycle frequency
    var speedCurve: [[String: Any]] = []
    let nSpeeds = 76
    for i in 0..<nSpeeds {
        let spd = Float(i) * 0.1
        let w = tree.evaluateWeights(speed: spd)
        let dur = tree.blendedCycleDuration(weights: w)
        speedCurve.append([
            "speed": Double(spd),
            "wIdle": Double(w[0]),
            "wWalk": Double(w[1]),
            "wRun": Double(w[2]),
            "freqHz": Double(1.0 / dur),
        ])
    }

    // Panel 2: Normalized phase timeline over t = 0..3.0 s during a Walk (2 m/s) -> Run (6 m/s) ramp
    var simTree = makeLocomotionTree()
    let rail = EventRail(events: [
        AnimationEvent(name: "Footstep_L", normalizedTime: 0.25),
        AnimationEvent(name: "Footstep_R", normalizedTime: 0.75),
    ])
    let dt: Float = 1.0 / 120.0
    let steps = 360 // 3.0 s
    var timeline: [[String: Any]] = []
    var firedList: [[String: Any]] = []

    for s in 0..<steps {
        let t = Float(s) * dt
        // Hold Walk (2.0 m/s) for [0, 0.8s], ramp smoothly to Run (6.0 m/s) over [0.8s, 2.0s], hold Run [2.0s, 3.0s]
        let spd: Float
        if t < 0.8 {
            spd = 2.0
        } else if t <= 2.0 {
            let u = (t - 0.8) / 1.2
            spd = 2.0 + 4.0 * u
        } else {
            spd = 6.0
        }
        let (sample, prevPhase, deltaPhase) = simTree.step(speed: spd, dt: dt)
        let events = rail.evaluate(prevPhase: prevPhase, deltaPhase: deltaPhase)
        for ev in events {
            let fireTime = t + ev.stepFraction * dt
            firedList.append([
                "t": Double(fireTime),
                "phase": Double(ev.normalizedTime),
                "name": ev.name,
            ])
        }
        timeline.append([
            "t": Double(t + dt),
            "speed": Double(spd),
            "phase": Double(sample.normalizedPhase),
            "freqHz": Double(sample.cycleFrequencyHz),
        ])
    }

    let payload: [String: Any] = [
        "speedCurve": speedCurve,
        "timeline": timeline,
        "firedEvents": firedList,
    ]
    let data = try! JSONSerialization.data(withJSONObject: payload, options: [])
    print(String(data: data, encoding: .utf8)!)
}

func runTests() {
    print("Animation State Machine & Blend Tree Tests")
    let tree = makeLocomotionTree()

    // 1. 1D blend weights sum to 1.0 across dense speed sweep [-1.0 .. 9.0]
    var maxWeightSumErr: Float = 0.0
    for i in -10...90 {
        let spd = Float(i) * 0.1
        let w = tree.evaluateWeights(speed: spd)
        let sum = w.reduce(0.0, +)
        maxWeightSumErr = max(maxWeightSumErr, abs(sum - 1.0))
    }
    check(maxWeightSumErr < 1e-6, String(format: "1D weights sum to 1.0 across [-1..9] m/s (maxErr=%.2e)", maxWeightSumErr))

    // 2. speed = 0.0 yields 100% Idle
    let wZero = tree.evaluateWeights(speed: 0.0)
    check(
        abs(wZero[0] - 1.0) < 1e-6 && wZero[1] == 0.0 && wZero[2] == 0.0,
        String(format: "speed=0 gives 100%% Idle (w=[%.2f, %.2f, %.2f])", wZero[0], wZero[1], wZero[2])
    )

    // 3. Midpoint speed (4.0 m/s between Walk 2.0 and Run 6.0) yields 50/50 weights & synced phase period
    var syncTree = makeLocomotionTree()
    let dtMid: Float = 0.016
    let (midSample, _, midDelta) = syncTree.step(speed: 4.0, dt: dtMid)
    let expectedDur: Float = 0.5 * 0.90 + 0.5 * 0.58 // 0.74 s
    let expectedDelta = dtMid / expectedDur
    let durErr = abs(midSample.blendedCycleDuration - expectedDur)
    let deltaErr = abs(midDelta - expectedDelta)
    check(
        abs(midSample.weights[1] - 0.5) < 1e-5 && abs(midSample.weights[2] - 0.5) < 1e-5 && durErr < 1e-5 && deltaErr < 1e-6,
        String(format: "midpoint 4.0 m/s blends 50/50 Walk/Run (period=%.3f s, deltaErr=%.2e)", midSample.blendedCycleDuration, deltaErr)
    )

    // 4. Phase stays monotonically continuous during a Walk->Run speed ramp (no backward jump or scissor drift)
    var rampTree = makeLocomotionTree()
    var prevFreq: Float = 0.0
    var freqMonotonic = true
    var maxSingleStepPhase: Float = 0.0
    for s in 0..<200 {
        let u = Float(s) / 199.0
        let spd = 2.0 + 4.0 * u
        let (smp, _, dp) = rampTree.step(speed: spd, dt: 1.0 / 60.0)
        if smp.cycleFrequencyHz < prevFreq - 1e-5 { freqMonotonic = false }
        prevFreq = smp.cycleFrequencyHz
        maxSingleStepPhase = max(maxSingleStepPhase, dp)
    }
    check(
        freqMonotonic && maxSingleStepPhase < 0.035 && abs(prevFreq - (1.0 / 0.58)) < 1e-3,
        String(format: "Walk->Run ramp advances frequency smoothly to %.3f Hz (maxStepPhase=%.4f)", prevFreq, maxSingleStepPhase)
    )

    // 5. 2D directional blend space sums to 1.0 across full sweep and isolates exact cardinal directions
    var max2DSumErr: Float = 0.0
    for deg in stride(from: 0, to: 360, by: 15) {
        let rad = Float(deg) * Float.pi / 180.0
        for r in [Float(0.0), 0.35, 0.75, 1.0, 1.5] {
            let w = BlendSpace2D.evaluate(input: SIMD2<Float>(cos(rad) * r, sin(rad) * r))
            max2DSumErr = max(max2DSumErr, abs(w.sum - 1.0))
        }
    }
    let wIdle2D = BlendSpace2D.evaluate(input: SIMD2<Float>(0, 0))
    let wFwd    = BlendSpace2D.evaluate(input: SIMD2<Float>(0, 1))
    let wBack   = BlendSpace2D.evaluate(input: SIMD2<Float>(0, -1))
    let wLeft   = BlendSpace2D.evaluate(input: SIMD2<Float>(-1, 0))
    let wRight  = BlendSpace2D.evaluate(input: SIMD2<Float>(1, 0))
    let cardinalsOK =
        abs(wIdle2D.idle - 1.0) < 1e-6 &&
        abs(wFwd.forward - 1.0) < 1e-6 &&
        abs(wBack.back - 1.0) < 1e-6 &&
        abs(wLeft.left - 1.0) < 1e-6 &&
        abs(wRight.right - 1.0) < 1e-6
    check(
        max2DSumErr < 1e-6 && cardinalsOK,
        String(format: "2D blend space sums to 1.0 (maxErr=%.2e) and isolates all 4 cardinals + Idle", max2DSumErr)
    )

    // 6. 2D diagonal input yields exact 50/50 Forward/Right with 0 Idle
    let diag = simd_normalize(SIMD2<Float>(1.0, 1.0))
    let wDiag = BlendSpace2D.evaluate(input: diag)
    check(
        abs(wDiag.idle) < 1e-5 && abs(wDiag.forward - 0.5) < 1e-5 && abs(wDiag.right - 0.5) < 1e-5,
        String(format: "2D diagonal yields 50/50 Forward/Right (F=%.3f, R=%.3f, Idle=%.3f)", wDiag.forward, wDiag.right, wDiag.idle)
    )

    // 7. Crossfade state machine transitions smoothly 0 -> 1 over transitionDuration (0.25 s)
    var sm = CrossfadeStateMachine(initialState: .idle)
    sm.transition(to: .locomotion, duration: 0.25)
    let wStart = sm.activeWeights()
    sm.step(dt: 0.125)
    let wHalf = sm.activeWeights()
    sm.step(dt: 0.125)
    let wEnd = sm.activeWeights()
    check(
        abs((wStart[.idle] ?? 0) - 1.0) < 1e-5 &&
        abs((wHalf[.idle] ?? 0) - 0.5) < 1e-5 &&
        abs((wHalf[.locomotion] ?? 0) - 0.5) < 1e-5 &&
        !sm.isTransitioning &&
        abs((wEnd[.locomotion] ?? 0) - 1.0) < 1e-5,
        String(format: "crossfade blends 0->0.5->1.0 cleanly over 0.25 s")
    )

    // 8. Mid-transition interrupt re-blends without single-frame snap and keeps weight sum == 1.0
    var smInt = CrossfadeStateMachine(initialState: .idle)
    smInt.transition(to: .locomotion, duration: 0.40)
    smInt.step(dt: 0.20) // Now 50% idle, 50% locomotion
    let beforeInterrupt = smInt.activeWeights()
    smInt.transition(to: .attack, duration: 0.20)
    let rightAfterInterrupt = smInt.activeWeights()
    var maxSnapJump: Float = 0.0
    for st in AnimState.allCases {
        let a = beforeInterrupt[st] ?? 0.0
        let b = rightAfterInterrupt[st] ?? 0.0
        maxSnapJump = max(maxSnapJump, abs(a - b))
    }
    var maxIntSumErr: Float = 0.0
    for _ in 0..<25 {
        smInt.step(dt: 0.01)
        let w = smInt.activeWeights()
        maxIntSumErr = max(maxIntSumErr, abs(w.values.reduce(0.0, +) - 1.0))
    }
    check(
        maxSnapJump < 1e-5 && maxIntSumErr < 1e-5 && !smInt.isTransitioning && (smInt.activeWeights()[.attack] ?? 0) > 0.999,
        String(format: "mid-transition interrupt has zero snap (jump=%.2e, sumErr=%.2e)", maxSnapJump, maxIntSumErr)
    )

    // 9. Event rail fires Footstep_L (0.25) and Footstep_R (0.75) exactly once per full loop
    let footRail = EventRail(events: [
        AnimationEvent(name: "Footstep_L", normalizedTime: 0.25),
        AnimationEvent(name: "Footstep_R", normalizedTime: 0.75),
    ])
    var loopTree = makeLocomotionTree()
    var countL = 0
    var countR = 0
    // Walk cycle duration = 0.90 s; run exactly 3 full loops = 2.70 s at 120 Hz (324 steps)
    for _ in 0..<324 {
        let (_, prev, dp) = loopTree.step(speed: 2.0, dt: 1.0 / 120.0)
        for ev in footRail.evaluate(prevPhase: prev, deltaPhase: dp) {
            if ev.name == "Footstep_L" { countL += 1 }
            if ev.name == "Footstep_R" { countR += 1 }
        }
    }
    check(countL == 3 && countR == 3, "event rail fires L/R footsteps exactly once per loop (3 loops -> L=\(countL), R=\(countR))")

    // 10. Event rail handles loop wrap-around 0.95 -> 0.05 firing event at 0.02 cleanly without skipping
    let wrapRail = EventRail(events: [
        AnimationEvent(name: "LoopStart", normalizedTime: 0.00),
        AnimationEvent(name: "HitWindow", normalizedTime: 0.02),
        AnimationEvent(name: "LateCue",   normalizedTime: 0.98),
    ])
    let wrapFired = wrapRail.evaluate(prevPhase: 0.95, deltaPhase: 0.10) // wraps 0.95 -> 0.05
    let wrapNames = wrapFired.map { $0.name }
    check(
        wrapNames == ["LateCue", "LoopStart", "HitWindow"],
        "loop wrap 0.95->0.05 fires events in exact chronological order (\(wrapNames.joined(separator: ", ")))"
    )

    // 11. Large multi-loop dt step fires repeated events cleanly in order without drops
    let multiFired = footRail.evaluate(prevPhase: 0.10, deltaPhase: 2.0) // exactly 2 full cycles
    let multiNames = multiFired.map { $0.name }
    check(
        multiNames == ["Footstep_L", "Footstep_R", "Footstep_L", "Footstep_R"],
        "multi-loop deltaPhase=2.0 fires all 4 events in exact order"
    )

    // 12. Determinism & throughput benchmark (100k locomotion controller ticks)
    func runReplay() -> (Float, Int) {
        var t = makeLocomotionTree()
        var m = CrossfadeStateMachine(initialState: .idle)
        m.transition(to: .locomotion, duration: 0.25)
        var firedCount = 0
        var phaseSum: Float = 0.0
        for i in 0..<240 {
            let spd = Float(i) / 240.0 * 6.0
            let (smp, prev, dp) = t.step(speed: spd, dt: 1.0 / 60.0)
            m.step(dt: 1.0 / 60.0)
            firedCount += footRail.evaluate(prevPhase: prev, deltaPhase: dp).count
            phaseSum += smp.normalizedPhase
        }
        return (phaseSum, firedCount)
    }
    let rep1 = runReplay()
    let rep2 = runReplay()

    let ticks = 100_000
    var bTree = makeLocomotionTree()
    var bSM = CrossfadeStateMachine(initialState: .locomotion)
    let t0 = DispatchTime.now().uptimeNanoseconds
    var sink: Float = 0.0
    for i in 0..<ticks {
        let spd = Float(i % 60) * 0.1
        let (smp, prev, dp) = bTree.step(speed: spd, dt: 1.0 / 60.0)
        bSM.step(dt: 1.0 / 60.0)
        let w2d = BlendSpace2D.evaluate(input: SIMD2<Float>(cos(Float(i) * 0.01), sin(Float(i) * 0.01)))
        let evs = footRail.evaluate(prevPhase: prev, deltaPhase: dp)
        sink += smp.normalizedPhase + w2d.forward + Float(evs.count)
    }
    let ns = DispatchTime.now().uptimeNanoseconds - t0
    let usPerTick = Double(ns) / 1e3 / Double(ticks)
    check(
        rep1.0.bitPattern == rep2.0.bitPattern && rep1.1 == rep2.1 && sink.isFinite,
        String(format: "determinism bit-identical & throughput %.3f us/tick (100k ticks)", usPerTick)
    )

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
