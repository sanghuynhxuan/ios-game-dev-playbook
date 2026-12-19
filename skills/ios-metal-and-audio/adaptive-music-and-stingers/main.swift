import Foundation

/// Runs a deterministic 16-second (8-bar at 120 BPM) interactive combat scenario.
func runTimelineScenario() -> (snapshots: [DirectorSnapshot], director: AdaptiveMusicDirector) {
    let dir = AdaptiveMusicDirector(bpm: 120.0, beatsPerBar: 4, initialState: .explore, initialIntensity: 0.1)
    let dt = 0.02 // 50 Hz fixed step (exact divisor of 0.5 s beat and 2.0 s bar)
    let totalSteps = 800 // 16.0 s = 8 bars
    var snaps: [DirectorSnapshot] = []
    snaps.reserveCapacity(totalSteps)

    for stepIdx in 0..<totalSteps {
        let t = Double(stepIdx) * dt

        // Intensity choreography: calm explore -> rising combat -> peak boss wave -> cool down
        if t < 3.5 {
            dir.setIntensity(0.10)
        } else if t < 11.5 {
            let u = (t - 3.5) / 8.0
            dir.setIntensity(0.10 + 0.88 * u)
        } else {
            let u = min(1.0, (t - 11.5) / 3.0)
            dir.setIntensity(0.98 - 0.78 * u)
        }

        // Mid-bar request at t = 2.6 s -> snaps to Bar 2 (4.0 s), 2.0 s equal-power crossfade
        if stepIdx == 130 {
            dir.requestState(.combat, quantize: .nextBar, fadeDuration: 2.0)
        }
        // Beat-quantized stinger cues during combat
        if stepIdx == 260 { // t = 5.20 s -> fires at 5.50 s (Bar 2 Beat 3)
            _ = dir.scheduleStinger(id: "combo_hit", quantize: .nextBeat, cooldownSeconds: 0.75)
        }
        if stepIdx == 385 { // t = 7.70 s -> fires at 8.00 s (Bar 4 Beat 0)
            _ = dir.scheduleStinger(id: "shield_break", quantize: .nextBeat, cooldownSeconds: 0.75)
        }
        if stepIdx == 505 { // t = 10.10 s -> fires at 10.50 s (Bar 5 Beat 1)
            _ = dir.scheduleStinger(id: "finisher", quantize: .nextBeat, cooldownSeconds: 0.75)
        }
        // Mid-bar request at t = 11.10 s -> snaps to Bar 6 (12.0 s)
        if stepIdx == 555 {
            dir.requestState(.victory, quantize: .nextBar, fadeDuration: 2.0)
        }

        snaps.append(dir.step(dt: dt))
    }
    return (snaps, dir)
}

if CommandLine.arguments.contains("--dump") {
    let (snaps, dir) = runTimelineScenario()
    var ts: [Double] = []
    var gExplore: [Double] = []
    var gCombat: [Double] = []
    var gVictory: [Double] = []
    var rmsPower: [Double] = []
    var intensityArr: [Double] = []
    var gBass: [Double] = []
    var gDrums: [Double] = []
    var gLead: [Double] = []

    for s in snaps {
        ts.append(s.time)
        gExplore.append(s.stateGains[.explore] ?? 0.0)
        gCombat.append(s.stateGains[.combat] ?? 0.0)
        gVictory.append(s.stateGains[.victory] ?? 0.0)
        rmsPower.append(s.combinedPower)
        intensityArr.append(s.intensity)
        gBass.append(s.stemGains["bass"] ?? 0.0)
        gDrums.append(s.stemGains["drums"] ?? 0.0)
        gLead.append(s.stemGains["lead"] ?? 0.0)
    }

    let stingersJSON: [[String: Any]] = dir.firedHistory.map { ev in
        [
            "id": ev.id,
            "requested_at": ev.requestedAt,
            "scheduled_time": ev.scheduledTime,
            "bar": ev.barIndex,
            "beat": ev.beatInBar,
        ]
    }

    let payload: [String: Any] = [
        "bpm": dir.clock.bpm,
        "beats_per_bar": dir.clock.beatsPerBar,
        "t": ts,
        "explore": gExplore,
        "combat": gCombat,
        "victory": gVictory,
        "rms_power": rmsPower,
        "intensity": intensityArr,
        "bass": gBass,
        "drums": gDrums,
        "lead": gLead,
        "stingers": stingersJSON,
        "cues": [
            ["label": "Req Combat", "req_t": 2.6, "fire_t": 4.0],
            ["label": "Req Victory", "req_t": 11.1, "fire_t": 12.0],
        ],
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

print("=== adaptive-music-and-stingers checks ===")

// 1. 120 BPM in 4/4 equals exact 0.5 s/beat and 2.0 s/bar
var clk = MusicalClock(bpm: 120.0, beatsPerBar: 4)
clk.advance(dt: 2.5)
check(
    abs(clk.secondsPerBeat - 0.5) < 1e-12 &&
    abs(clk.secondsPerBar - 2.0) < 1e-12 &&
    clk.barIndex == 1 && clk.beatInBar == 1 && abs(clk.beatPhase) < 1e-9,
    "120 BPM in 4/4 equals exact 0.5 s/beat and 2.0 s/bar (2.5 s -> bar 1, beat 1)"
)

// 2. Mid-bar state request waits until exact next bar boundary before starting crossfade
let d1 = AdaptiveMusicDirector(bpm: 120.0, beatsPerBar: 4, initialState: .explore)
for _ in 0..<130 { d1.step(dt: 0.02) } // t = 2.60 s (Bar 1 Beat 1.2)
d1.requestState(.combat, quantize: .nextBar, fadeDuration: 2.0)
var stayedExploreBeforeBar = true
for _ in 0..<69 { // advance to t = 3.98 s
    let snap = d1.step(dt: 0.02)
    if (snap.stateGains[.explore] ?? 0.0) < 0.999999 || (snap.stateGains[.combat] ?? 1.0) > 1e-6 {
        stayedExploreBeforeBar = false
    }
}
let atBar = d1.step(dt: 0.02) // t = 4.00 s (Bar 2 Beat 0)
let afterBar = d1.step(dt: 0.02) // t = 4.02 s (crossfade active)
check(
    stayedExploreBeforeBar &&
    abs(atBar.time - 4.0) < 1e-9 &&
    d1.activeCrossfade != nil &&
    (afterBar.stateGains[.combat] ?? 0.0) > 0.0 &&
    (afterBar.stateGains[.explore] ?? 1.0) < 1.0,
    "mid-bar explore->combat request at 2.6 s waits until exact Bar 2 (4.0 s) before crossfading"
)

// 3. Beat-quantized stinger fires on exact next beat boundary
let d2 = AdaptiveMusicDirector(bpm: 120.0, beatsPerBar: 4, initialState: .combat)
for _ in 0..<210 { d2.step(dt: 0.02) } // t = 4.20 s (Bar 2 Beat 0.4)
let queued = d2.scheduleStinger(id: "combo", quantize: .nextBeat, cooldownSeconds: 0.75)
var firedEvent: FiredStingerEvent? = nil
for _ in 0..<30 {
    let snap = d2.step(dt: 0.02)
    if let first = snap.firedStingers.first {
        firedEvent = first
        break
    }
}
check(
    queued &&
    firedEvent != nil &&
    abs(firedEvent!.scheduledTime - 4.5) < 1e-9 &&
    abs(firedEvent!.firedTime - 4.5) < 1e-9 &&
    firedEvent!.barIndex == 2 && firedEvent!.beatInBar == 1,
    "beat-quantized stinger requested at 4.2 s fires on exact next beat at 4.5 s (bar 2 beat 1)"
)

// 4. Equal-power crossfade keeps gainA^2 + gainB^2 == 1.0 within 1e-5 at every t in [0, 1]
var maxPowerErr = 0.0
for i in 0...100 {
    let t = Double(i) / 100.0
    let (a, b) = equalPowerCrossfade(t: t)
    let err = abs((a * a + b * b) - 1.0)
    if err > maxPowerErr { maxPowerErr = err }
}
check(
    maxPowerErr < 1e-5,
    String(format: "equal-power crossfade holds gainA^2 + gainB^2 == 1.0 across [0,1] (max err %.2e)", maxPowerErr)
)

// 5. Linear crossfade drops -3.01 dB at midpoint while equal-power stays 0.00 dB
let (linA, linB) = linearCrossfade(t: 0.5)
let (eqA, eqB) = equalPowerCrossfade(t: 0.5)
let linDb = powerToDb(linA * linA + linB * linB)
let eqDb = powerToDb(eqA * eqA + eqB * eqB)
check(
    abs(linDb - (-3.0103)) < 0.01 && abs(eqDb) < 1e-9,
    String(format: "midpoint RMS: linear dips %.2f dB whereas equal-power stays %.2f dB", linDb, eqDb)
)

// 6. Vertical stems activate monotonically as intensity rises 0.0 -> 0.5 -> 1.0
let d3 = AdaptiveMusicDirector(bpm: 120.0, initialIntensity: 0.0)
d3.setIntensity(0.0)
for _ in 0..<100 { d3.step(dt: 0.05) }
let b0 = d3.stemGain(named: "bass"), dr0 = d3.stemGain(named: "drums"), l0 = d3.stemGain(named: "lead")

d3.setIntensity(0.5)
for _ in 0..<100 { d3.step(dt: 0.05) }
let b5 = d3.stemGain(named: "bass"), dr5 = d3.stemGain(named: "drums"), l5 = d3.stemGain(named: "lead")

d3.setIntensity(1.0)
for _ in 0..<100 { d3.step(dt: 0.05) }
let b1 = d3.stemGain(named: "bass"), dr1 = d3.stemGain(named: "drums"), l1 = d3.stemGain(named: "lead")

check(
    b0 < 1e-3 && dr0 < 1e-3 && l0 < 1e-3 &&
    b5 > 0.99 && dr5 > 0.40 && dr5 < 0.46 && l5 < 1e-3 &&
    b1 > 0.99 && dr1 > 0.99 && l1 > 0.99,
    "vertical stems (bass/drums/lead) activate monotonically from intensity 0.0 -> 0.5 -> 1.0"
)

// 7. Half-life smoothing is framerate-independent (dt=0.01 vs dt=0.05 over 1.0 s)
var sFast = StemLayer(name: "bass", fadeInStart: 0.0, fadeInEnd: 1.0, halfLifeSeconds: 0.35, initialGain: 0.0)
var sSlow = StemLayer(name: "bass", fadeInStart: 0.0, fadeInEnd: 1.0, halfLifeSeconds: 0.35, initialGain: 0.0)
for _ in 0..<100 { sFast.step(intensity: 1.0, dt: 0.01) }
for _ in 0..<20 { sSlow.step(intensity: 1.0, dt: 0.05) }
check(
    abs(sFast.gain - sSlow.gain) < 1e-6,
    String(format: "half-life stem smoothing is dt-independent (diff %.2e over 1.0 s)", abs(sFast.gain - sSlow.gain))
)

// 8. Rapid back-and-forth state requests cancel superseded pending transitions cleanly
let d4 = AdaptiveMusicDirector(bpm: 120.0, initialState: .explore)
d4.step(dt: 0.5) // t = 0.5 s
d4.requestState(.combat, quantize: .nextBar, fadeDuration: 1.0)
d4.requestState(.boss, quantize: .nextBar, fadeDuration: 1.0)
d4.requestState(.explore, quantize: .nextBar, fadeDuration: 1.0) // back to current state cancels pending!
for _ in 0..<100 { d4.step(dt: 0.02) } // advance past bar 1 (2.0 s)
check(
    d4.pendingTransition == nil &&
    d4.activeCrossfade == nil &&
    d4.activeState == .explore &&
    d4.canceledTransitionCount == 2,
    "rapid combat->boss->explore requests cancel superseded pending transitions cleanly"
)

// 9. Stinger cooldown suppresses overlapping spam and allows re-trigger after cooldown
let d5 = AdaptiveMusicDirector(bpm: 120.0, initialState: .combat)
d5.step(dt: 0.1) // t = 0.1 -> next beat 0.5
let firstReq = d5.scheduleStinger(id: "fanfare", quantize: .nextBeat, cooldownSeconds: 1.0)
let spamSameBeat = d5.scheduleStinger(id: "fanfare", quantize: .nextBeat, cooldownSeconds: 1.0)
for _ in 0..<25 { d5.step(dt: 0.02) } // t = 0.6 (fired at 0.5)
let spamInCooldown = d5.scheduleStinger(id: "fanfare", quantize: .nextBeat, cooldownSeconds: 1.0) // would be 1.0 (0.5 s after 0.5 < 1.0)
for _ in 0..<30 { d5.step(dt: 0.02) } // t = 1.2 -> next beat 1.5 (1.0 s after 0.5 >= 1.0)
let afterCooldown = d5.scheduleStinger(id: "fanfare", quantize: .nextBeat, cooldownSeconds: 1.0)
for _ in 0..<25 { d5.step(dt: 0.02) } // t = 1.7 (fires at 1.5)
check(
    firstReq && !spamSameBeat && !spamInCooldown && afterCooldown &&
    d5.suppressedStingerCount == 2 && d5.firedHistory.count == 2,
    "stinger cooldown suppresses 2 spam calls and allows re-trigger once 1.0 s cooldown elapses"
)

// 10. Crossfade completes cleanly at triggerTime + fadeDuration
let d6 = AdaptiveMusicDirector(bpm: 120.0, initialState: .explore)
d6.step(dt: 0.5)
d6.requestState(.boss, quantize: .nextBar, fadeDuration: 2.0) // triggers at 2.0, finishes at 4.0
for _ in 0..<175 { d6.step(dt: 0.02) } // t = 4.00 s
let finalGains = d6.currentStateGains()
check(
    d6.activeState == .boss &&
    d6.activeCrossfade == nil &&
    finalGains[.boss] == 1.0 &&
    finalGains[.explore] == 0.0,
    "equal-power crossfade completes cleanly at 4.0 s with activeState == .boss and 0 residual explore gain"
)

// 11. Full 16-second scenario hits all 3 beat-quantized stingers and maintains constant RMS
let (runA, dirA) = runTimelineScenario()
let maxScenarioRmsDrift = runA.map { abs($0.combinedPower - 1.0) }.max() ?? 1.0
let expectedStingerTimes = [5.5, 8.0, 10.5]
let stingerTimesMatch = dirA.firedHistory.count == 3 && zip(dirA.firedHistory, expectedStingerTimes).allSatisfy {
    abs($0.scheduledTime - $1) < 1e-9
}
check(
    stingerTimesMatch && maxScenarioRmsDrift < 1e-9 && dirA.activeState == .victory,
    String(format: "16 s scenario hits exact stingers [5.5, 8.0, 10.5 s], ends .victory, RMS drift %.2e", maxScenarioRmsDrift)
)

// 12. Determinism check
let (runB, dirB) = runTimelineScenario()
check(
    runA == runB && dirA.firedHistory == dirB.firedHistory,
    "16 s adaptive music simulation is strictly deterministic across repeated runs"
)

let midCrossfadeSnap = runA[250] // t = 5.02 s (midpoint of 4.0->6.0 crossfade)
print("\n--- Measured Adaptive Music Metrics ---")
print(String(format: "Mid-crossfade (t=%.2f s): explore=%.4f, combat=%.4f, RMS power=%.6f (%.3f dB)",
             midCrossfadeSnap.time,
             midCrossfadeSnap.stateGains[.explore] ?? 0,
             midCrossfadeSnap.stateGains[.combat] ?? 0,
             midCrossfadeSnap.combinedPower,
             powerToDb(midCrossfadeSnap.combinedPower)))
print(String(format: "Linear midpoint dip: %.2f dB vs Equal-power: %.2f dB", linDb, eqDb))
print("Stingers fired: \(dirA.firedHistory.map { "\($0.id)@\($0.scheduledTime)s(bar\($0.barIndex):b\($0.beatInBar))" }.joined(separator: ", "))")

if failedChecks > 0 {
    print("FAILED: \(failedChecks) check(s)")
    exit(1)
}
print("all checks PASS")
