import Foundation

var checksPassed = 0

func check(_ cond: @autoclosure () -> Bool, _ msg: String) {
    if cond() {
        checksPassed += 1
    } else {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

func runDump() {
    let chart = makeShowcaseChart(noteCount: 160)
    let sim = simulateNoisyPlayer(chart: chart, seed: 20260406, trueLatencyMs: 42.0, jitterStdDevMs: 16.0)
    let win = TimingWindows()

    func summarize(_ eng: RhythmEngine) -> [String: Any] {
        return [
            "errors": eng.events.map { $0.signedErrorMs },
            "accuracy": eng.accuracyPercent,
            "grade": eng.grade.rawValue,
            "score": eng.score,
            "maxCombo": eng.maxCombo,
            "meanError": eng.meanSignedErrorMs,
            "counts": [
                "marvelous": eng.counts[.marvelous, default: 0],
                "perfect": eng.counts[.perfect, default: 0],
                "great": eng.counts[.great, default: 0],
                "good": eng.counts[.good, default: 0],
                "miss": eng.counts[.miss, default: 0],
            ],
        ]
    }

    let payload: [String: Any] = [
        "trueLatencyMs": 42.0,
        "estimatedOffsetMs": sim.estimatedOffsetMs,
        "windows": [
            "marvelous": win.marvelousMs,
            "perfect": win.perfectMs,
            "great": win.greatMs,
            "good": win.goodMs,
        ],
        "uncalibrated": summarize(sim.uncalibrated),
        "calibrated": summarize(sim.calibrated),
    ]
    if let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
       let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

if CommandLine.arguments.contains("--dump") {
    runDump()
    exit(0)
}

// 1. Exact hit scores Marvelous with zero signed error
do {
    let chart = [Note(id: 1, lane: 0, hitTimeMs: 1000.0)]
    var eng = RhythmEngine(chart: chart)
    let ev = eng.processTap(lane: 0, rawTimeMs: 1000.0)
    check(ev?.judgement == .marvelous && abs((ev?.signedErrorMs ?? 99.0)) < 1e-9 && eng.combo == 1,
          "Exact hit at 1000ms must score Marvelous with 0ms error")
}

// 2. Boundary errors classify into exact Marvelous / Perfect / Great / Good / Miss buckets
do {
    let w = TimingWindows()
    check(w.classify(absErrorMs: 0.0) == .marvelous &&
          w.classify(absErrorMs: 22.0) == .marvelous &&
          w.classify(absErrorMs: 22.1) == .perfect &&
          w.classify(absErrorMs: 45.0) == .perfect &&
          w.classify(absErrorMs: 45.1) == .great &&
          w.classify(absErrorMs: 90.0) == .great &&
          w.classify(absErrorMs: 90.1) == .good &&
          w.classify(absErrorMs: 135.0) == .good &&
          w.classify(absErrorMs: 135.1) == .miss,
          "Timing window boundary classification must match +/-22, 45, 90, 135 ms exactly")
}

// 3. Early (negative) vs late (positive) signed error tracking is preserved accurately
do {
    let chart = [
        Note(id: 1, lane: 0, hitTimeMs: 1000.0),
        Note(id: 2, lane: 1, hitTimeMs: 2000.0),
    ]
    var eng = RhythmEngine(chart: chart)
    let eEarly = eng.processTap(lane: 0, rawTimeMs: 970.0)   // -30ms (early Perfect)
    let eLate = eng.processTap(lane: 1, rawTimeMs: 2060.0)   // +60ms (late Great)
    check(eEarly?.judgement == .perfect && abs((eEarly?.signedErrorMs ?? 0) - (-30.0)) < 1e-9 &&
          eLate?.judgement == .great && abs((eLate?.signedErrorMs ?? 0) - 60.0) < 1e-9 &&
          eng.earlyCount == 1 && eng.lateCount == 1,
          "Signed early/late errors and counters must be preserved cleanly")
}

// 4. Missed note past outer window (+135ms) auto-misses and resets combo
do {
    let chart = [
        Note(id: 1, lane: 0, hitTimeMs: 1000.0),
        Note(id: 2, lane: 1, hitTimeMs: 1500.0),
        Note(id: 3, lane: 2, hitTimeMs: 2000.0),
    ]
    var eng = RhythmEngine(chart: chart)
    _ = eng.processTap(lane: 0, rawTimeMs: 1005.0) // combo = 1
    // Skip note 2 completely, tap note 3 at 2000ms (note 2 is now 500ms late > 135ms)
    let ev3 = eng.processTap(lane: 2, rawTimeMs: 2000.0)
    check(eng.counts[.miss] == 1 && eng.noteStates[1] == .missed && ev3?.comboAfter == 1 && eng.maxCombo == 1,
          "Un-tapped note past +135ms must auto-miss and reset combo before note 3 increments to 1")
}

// 5. Duplicate tap on the same note cannot double-score
do {
    let chart = [Note(id: 1, lane: 0, hitTimeMs: 1000.0)]
    var eng = RhythmEngine(chart: chart)
    let first = eng.processTap(lane: 0, rawTimeMs: 1000.0)
    let second = eng.processTap(lane: 0, rawTimeMs: 1010.0)
    check(first != nil && second == nil && eng.totalJudgements == 1 && eng.combo == 1,
          "Duplicate tap on an already judged note must return nil and never double-score")
}

// 6. Hold note scores both head press and tail release cleanly
do {
    let chart = [Note(id: 1, lane: 0, hitTimeMs: 1000.0, holdDurationMs: 400.0)]
    var eng = RhythmEngine(chart: chart)
    let head = eng.processTap(lane: 0, rawTimeMs: 1008.0)       // +8ms Marvelous
    let dupTap = eng.processTap(lane: 0, rawTimeMs: 1050.0)     // must be ignored while holding
    let tail = eng.processRelease(lane: 0, rawTimeMs: 1412.0)   // +12ms Marvelous
    check(head?.judgement == .marvelous && head?.isHoldTail == false &&
          dupTap == nil &&
          tail?.judgement == .marvelous && tail?.isHoldTail == true &&
          eng.combo == 2 && eng.totalJudgements == 2,
          "Hold note must judge head and tail separately and ignore mid-hold duplicate taps")
}

// 7. Early hold release downgrades tail judgement or breaks combo if dropped far too early
do {
    let chart = [
        Note(id: 1, lane: 0, hitTimeMs: 1000.0, holdDurationMs: 400.0), // tail at 1400ms
        Note(id: 2, lane: 1, hitTimeMs: 2000.0, holdDurationMs: 400.0), // tail at 2400ms
    ]
    var eng = RhythmEngine(chart: chart)
    // Slightly early release (-70ms -> downgraded to Great, combo preserved)
    _ = eng.processTap(lane: 0, rawTimeMs: 1000.0)
    let tailDowngraded = eng.processRelease(lane: 0, rawTimeMs: 1330.0)
    // Dropped far too early (-220ms -> Miss, breaks combo to 0)
    _ = eng.processTap(lane: 1, rawTimeMs: 2000.0)
    let tailDropped = eng.processRelease(lane: 1, rawTimeMs: 2180.0)
    check(tailDowngraded?.judgement == .great && tailDowngraded?.comboAfter == 2 &&
          tailDropped?.judgement == .miss && tailDropped?.comboAfter == 0,
          "Slightly early release must downgrade to Great; far-too-early release must Miss and break combo")
}

// 8. Calibration trimmed-mean recovers true +42ms latency offset within 3ms despite heavy outliers
var recoveredOffset = 0.0
do {
    var rng = SplitMix64(seed: 1337)
    var samples: [Double] = []
    for i in 0..<30 {
        if i == 2 { samples.append(-180.0) }
        else if i == 9 { samples.append(240.0) }
        else if i == 17 { samples.append(210.0) }
        else if i == 24 { samples.append(-145.0) }
        else { samples.append(42.0 + rng.nextGaussian(mean: 0.0, stdDev: 8.0)) }
    }
    recoveredOffset = LatencyCalibrator.estimateOffsetMs(rawErrorsMs: samples, trimFraction: 0.20)
    check(abs(recoveredOffset - 42.0) <= 3.0,
          "Trimmed-mean calibration must recover +42ms within 3ms despite outliers (got \(recoveredOffset)ms)")
}

// 9. Accuracy weighting and S / A / B / C / D letter grades are exact
do {
    check(LetterGrade.from(accuracyPercent: 95.0) == .S &&
          LetterGrade.from(accuracyPercent: 94.9) == .A &&
          LetterGrade.from(accuracyPercent: 88.0) == .A &&
          LetterGrade.from(accuracyPercent: 75.0) == .B &&
          LetterGrade.from(accuracyPercent: 60.0) == .C &&
          LetterGrade.from(accuracyPercent: 59.9) == .D,
          "Grade thresholds must classify S/A/B/C/D cleanly")
    // Verify exact weighted accuracy formula: 2 Marvelous (1.0) + 1 Perfect (0.9) + 1 Great (0.65) = 3.55 / 4 = 88.75% -> A
    let chart = (0..<4).map { Note(id: $0 + 1, lane: $0, hitTimeMs: Double(($0 + 1) * 500)) }
    var eng = RhythmEngine(chart: chart)
    _ = eng.processTap(lane: 0, rawTimeMs: 500.0)
    _ = eng.processTap(lane: 1, rawTimeMs: 1010.0)
    _ = eng.processTap(lane: 2, rawTimeMs: 1535.0)
    _ = eng.processTap(lane: 3, rawTimeMs: 2070.0)
    check(abs(eng.accuracyPercent - 88.75) < 1e-6 && eng.grade == .A,
          "Weighted accuracy must equal 88.75% (A) (got \(eng.accuracyPercent)% / \(eng.grade))")
}

// 10 & 11. Noisy player simulation: calibration centers mean error near 0ms and lifts accuracy/Marvelous rate substantially
let showcaseChart = makeShowcaseChart(noteCount: 160)
let simRes = simulateNoisyPlayer(chart: showcaseChart, seed: 20260406, trueLatencyMs: 42.0, jitterStdDevMs: 16.0)
let uncalAcc = simRes.uncalibrated.accuracyPercent
let calAcc = simRes.calibrated.accuracyPercent
let uncalMarv = simRes.uncalibrated.counts[.marvelous, default: 0]
let calMarv = simRes.calibrated.counts[.marvelous, default: 0]

check(abs(simRes.uncalibrated.meanSignedErrorMs - 42.0) < 6.0 && abs(simRes.calibrated.meanSignedErrorMs) < 5.0,
      "Calibration must recenter mean timing error from ~+42ms to near 0ms (uncal=\(simRes.uncalibrated.meanSignedErrorMs), cal=\(simRes.calibrated.meanSignedErrorMs))")
check(calAcc > uncalAcc + 8.0 && calMarv > uncalMarv * 3 && simRes.calibrated.grade == .S,
      "Calibrated run must dramatically raise accuracy and Marvelous count (uncal=\(uncalAcc)% m=\(uncalMarv), cal=\(calAcc)% m=\(calMarv), grade=\(simRes.calibrated.grade))")

// 12. Determinism across identical seeded runs
do {
    let a = simulateNoisyPlayer(chart: showcaseChart, seed: 20260406, trueLatencyMs: 42.0, jitterStdDevMs: 16.0)
    let b = simulateNoisyPlayer(chart: showcaseChart, seed: 20260406, trueLatencyMs: 42.0, jitterStdDevMs: 16.0)
    check(a.estimatedOffsetMs == b.estimatedOffsetMs &&
          a.calibrated.score == b.calibrated.score &&
          a.calibrated.events == b.calibrated.events,
          "Seeded noisy-player simulation must be bit-for-bit deterministic")
}

print(String(format: "Calib est=%.2fms (true +42ms) | Uncal: acc=%.1f%% (%@) marv=%d mean=%+.1fms | Cal: acc=%.1f%% (%@) marv=%d mean=%+.1fms",
             simRes.estimatedOffsetMs,
             uncalAcc, simRes.uncalibrated.grade.rawValue, uncalMarv, simRes.uncalibrated.meanSignedErrorMs,
             calAcc, simRes.calibrated.grade.rawValue, calMarv, simRes.calibrated.meanSignedErrorMs))
print("Passed \(checksPassed) checks - all checks PASS")
