import Foundation

var passedChecks = 0

func check(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
    passedChecks += 1
}

func dumpRaceJSON() {
    let fair = RubberBandConfig.boundedFair
    let uncapped = RubberBandConfig.uncappedAggressive
    let none = RubberBandConfig.noRubberBand

    struct CurvePoint: Codable {
        let gap: Double
        let fairNormal: Double
        let fairMidTaper: Double
        let fairFinish: Double
        let uncapped: Double
    }
    struct SeriesPoint: Codable {
        let progress: Double
        let gap: Double
        let mult: Double
    }
    struct RaceDump: Codable {
        let label: String
        let playerWon: Bool
        let meanAbsGap: Double
        let finalGap: Double
        let series: [SeriesPoint]
    }
    struct DumpPayload: Codable {
        let deadband: Double
        let minScale: Double
        let maxScale: Double
        let taperStart: Double
        let taperZero: Double
        let curve: [CurvePoint]
        let races: [RaceDump]
    }

    var curve: [CurvePoint] = []
    for i in -80...80 {
        let g = Double(i)
        curve.append(CurvePoint(
            gap: g,
            fairNormal: fair.paceMultiplier(gapMeters: g, raceProgress: 0.40),
            fairMidTaper: fair.paceMultiplier(gapMeters: g, raceProgress: 0.90),
            fairFinish: fair.paceMultiplier(gapMeters: g, raceProgress: 0.98),
            uncapped: uncapped.paceMultiplier(gapMeters: g, raceProgress: 0.40)
        ))
    }

    // Compare 3 policies against a slightly faster skilled player (62.5 m/s vs 60.0 m/s AI)
    // starting from an early launch lead (+25m) with a brief corner wobble at progress 0.88.
    let circuit = CircuitSpec(lapLengthMeters: 1000.0, totalLaps: 3)
    let rNone = RaceSimulator.simulate(circuit: circuit, config: none, playerBaseSpeed: 62.5, aiBaseSpeed: 60.0, seed: 77, sampleEverySteps: 12, playerMistakeProgress: 0.88, playerInitialLeadMeters: 25.0)
    let rUncapped = RaceSimulator.simulate(circuit: circuit, config: uncapped, playerBaseSpeed: 62.5, aiBaseSpeed: 60.0, seed: 77, sampleEverySteps: 12, playerMistakeProgress: 0.88, playerInitialLeadMeters: 25.0)
    let rFair = RaceSimulator.simulate(circuit: circuit, config: fair, playerBaseSpeed: 62.5, aiBaseSpeed: 60.0, seed: 77, sampleEverySteps: 12, playerMistakeProgress: 0.88, playerInitialLeadMeters: 25.0)

    func pack(_ label: String, _ r: RaceResult) -> RaceDump {
        RaceDump(
            label: label,
            playerWon: r.playerWon,
            meanAbsGap: r.meanAbsGapMeters,
            finalGap: r.finalGapMeters,
            series: r.samples.map { SeriesPoint(progress: $0.raceProgress, gap: $0.gapMeters, mult: $0.aiMultiplier) }
        )
    }

    let payload = DumpPayload(
        deadband: fair.deadbandMeters,
        minScale: fair.minScale,
        maxScale: fair.maxScale,
        taperStart: fair.taperStartProgress,
        taperZero: fair.taperZeroProgress,
        curve: curve,
        races: [
            pack("No Rubber-Band", rNone),
            pack("Uncapped Aggressive", rUncapped),
            pack("Fair Bounded + Taper", rFair),
        ]
    )

    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? enc.encode(payload), let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

func runStats() {
    let circuit = CircuitSpec(lapLengthMeters: 1000.0, totalLaps: 3)
    let configs: [(String, RubberBandConfig)] = [
        ("none", .noRubberBand),
        ("uncapped", .uncappedAggressive),
        ("bounded_fair", .boundedFair),
    ]
    for (profileName, pSpeed) in [("faster_player(62.5)", 62.5), ("slower_player(57.5)", 57.5)] {
        for (name, cfg) in configs {
            let r = RaceSimulator.simulate(circuit: circuit, config: cfg, playerBaseSpeed: pSpeed, aiBaseSpeed: 60.0, seed: 77)
            let pPad = profileName.padding(toLength: 19, withPad: " ", startingAt: 0)
            let cPad = name.padding(toLength: 12, withPad: " ", startingAt: 0)
            print(String(format: "RACE profile=%@ policy=%@ playerWon=%@ meanAbsGap=%6.2fm finalGap=%+7.2fm multRange=[%.3f..%.3f] finishMult=%.3f",
                         pPad, cPad, r.playerWon ? "YES" : "NO ",
                         r.meanAbsGapMeters, r.finalGapMeters,
                         r.minMultiplierSeen, r.maxMultiplierSeen, r.finalStretchMaxMult))
        }
    }

    // Benchmark 100 full 3-lap races at 60 Hz
    let t0 = Date()
    var wins = 0
    for s in 1...100 {
        let r = RaceSimulator.simulate(circuit: circuit, config: .boundedFair, playerBaseSpeed: 62.5, aiBaseSpeed: 60.0, seed: UInt64(s * 997), sampleEverySteps: 60)
        if r.playerWon { wins += 1 }
    }
    let totalMs = Date().timeIntervalSince(t0) * 1000.0
    print(String(format: "BENCH races=100 playerWins=%d totalMs=%.2f msPerRace=%.3f", wins, totalMs, totalMs / 100.0))
}

if CommandLine.arguments.contains("--dump") {
    dumpRaceJSON()
    exit(0)
}

if CommandLine.arguments.contains("--stats") {
    runStats()
    exit(0)
}

// MARK: - Verification Checks

let fair = RubberBandConfig.boundedFair
let circuit = CircuitSpec(lapLengthMeters: 1000.0, totalLaps: 3)

// 1. Within deadband [-5m, +5m], pace multiplier is strictly 1.0
do {
    let probes = [-5.0, -3.2, -0.5, 0.0, 0.5, 3.2, 5.0]
    let allUnit = probes.allSatisfy { abs(fair.paceMultiplier(gapMeters: $0, raceProgress: 0.4) - 1.0) < 1e-12 }
    check(allUnit, "within +/-5m deadband AI pace multiplier must be strictly 1.0")
}

// 2. Trailing AI speeds up smoothly and never exceeds maxScale (1.08)
do {
    let m15 = fair.paceMultiplier(gapMeters: -15.0, raceProgress: 0.4)
    let m35 = fair.paceMultiplier(gapMeters: -35.0, raceProgress: 0.4)
    let m500 = fair.paceMultiplier(gapMeters: -500.0, raceProgress: 0.4)
    check(m15 > 1.0 && m35 > m15 && m500 <= fair.maxScale + 1e-12 && abs(m500 - fair.maxScale) < 1e-9,
          "trailing AI must speed up monotonically and saturate cleanly at maxScale")
}

// 3. Leading AI slows down smoothly and never drops below minScale (0.90)
do {
    let m15 = fair.paceMultiplier(gapMeters: 15.0, raceProgress: 0.4)
    let m35 = fair.paceMultiplier(gapMeters: 35.0, raceProgress: 0.4)
    let m500 = fair.paceMultiplier(gapMeters: 500.0, raceProgress: 0.4)
    check(m15 < 1.0 && m35 < m15 && m500 >= fair.minScale - 1e-12 && abs(m500 - fair.minScale) < 1e-9,
          "leading AI must slow down monotonically and saturate cleanly at minScale")
}

// 4. Smooth ramp has zero step discontinuity across [-100m, +100m]
do {
    var maxStep = 0.0
    var prev = fair.paceMultiplier(gapMeters: -100.0, raceProgress: 0.4)
    for step in -199...200 {
        let g = Double(step) * 0.5
        let cur = fair.paceMultiplier(gapMeters: g, raceProgress: 0.4)
        let d = abs(cur - prev)
        if d > maxStep { maxStep = d }
        prev = cur
    }
    check(maxStep < 0.004, "smoothstep ramp must have no step discontinuity (max 0.5m delta \(maxStep))")
}

// 5. Final-lap fairness taper smoothly fades boost across [0.85, 0.95] and disables boost in [0.95, 1.0]
do {
    let mMid = fair.paceMultiplier(gapMeters: -60.0, raceProgress: 0.50)
    let mTaperHalf = fair.paceMultiplier(gapMeters: -60.0, raceProgress: 0.90)
    let mFinish = fair.paceMultiplier(gapMeters: -60.0, raceProgress: 0.96)
    let mLine = fair.paceMultiplier(gapMeters: -60.0, raceProgress: 1.00)
    check(abs(mMid - fair.maxScale) < 1e-9
          && mTaperHalf > 1.0 && mTaperHalf < mMid
          && abs(mFinish - 1.0) < 1e-12
          && abs(mLine - 1.0) < 1e-12,
          "final-lap taper must fade boost smoothly and disable it completely on the final stretch")
}

// 6. Final-lap taper does NOT disable leading slowdown (or cause positive boost when leading)
do {
    let mLeadFinish = fair.paceMultiplier(gapMeters: 60.0, raceProgress: 0.98)
    check(abs(mLeadFinish - fair.minScale) < 1e-9,
          "leading slowdown should stay bounded at minScale even on the final stretch")
}

// 7. Bounded fair rubber-band keeps average gap strictly tighter than no rubber-band (faster player)
do {
    let rNone = RaceSimulator.simulate(circuit: circuit, config: .noRubberBand, playerBaseSpeed: 62.5, aiBaseSpeed: 60.0, seed: 77)
    let rFair = RaceSimulator.simulate(circuit: circuit, config: .boundedFair, playerBaseSpeed: 62.5, aiBaseSpeed: 60.0, seed: 77)
    check(rFair.meanAbsGapMeters < rNone.meanAbsGapMeters * 0.65,
          "bounded fair rubber-band must keep faster-player race noticeably tighter than no rubber-band")
}

// 8. Bounded fair rubber-band also tightens average gap for a slightly slower player
do {
    let rNone = RaceSimulator.simulate(circuit: circuit, config: .noRubberBand, playerBaseSpeed: 57.5, aiBaseSpeed: 60.0, seed: 77)
    let rFair = RaceSimulator.simulate(circuit: circuit, config: .boundedFair, playerBaseSpeed: 57.5, aiBaseSpeed: 60.0, seed: 77)
    check(rFair.meanAbsGapMeters < rNone.meanAbsGapMeters * 0.60,
          "bounded fair rubber-band must keep slower-player race noticeably tighter than no rubber-band")
}

// 9. Faster player still wins decisively under fair rails with zero final-stretch boost
do {
    let rFair = RaceSimulator.simulate(circuit: circuit, config: .boundedFair, playerBaseSpeed: 62.5, aiBaseSpeed: 60.0, seed: 77)
    check(rFair.playerWon && rFair.finalGapMeters < -15.0 && rFair.finalStretchMaxMult <= 1.0 + 1e-12,
          "faster player must win decisively under bounded fair rails without final-stretch AI boost")
}

// 10. Uncapped aggressive policy applies unrealistic warp boost (> 1.25x) and keeps boosting on finish straight,
// while bounded fair policy respects maxScale (1.08x) and disables boost on finish straight
do {
    let rUncapped = RaceSimulator.simulate(circuit: circuit, config: .uncappedAggressive, playerBaseSpeed: 62.5, aiBaseSpeed: 60.0, seed: 77, playerInitialLeadMeters: 35.0)
    let rFair = RaceSimulator.simulate(circuit: circuit, config: .boundedFair, playerBaseSpeed: 62.5, aiBaseSpeed: 60.0, seed: 77, playerInitialLeadMeters: 35.0)
    check(rUncapped.maxMultiplierSeen > 1.25
          && rUncapped.finalStretchMaxMult > 1.02
          && rFair.maxMultiplierSeen <= fair.maxScale + 1e-12
          && rFair.finalStretchMaxMult <= 1.0 + 1e-12
          && rFair.playerWon,
          "uncapped policy should overshoot realistic pace and boost at finish while bounded policy stays within fair rails")
}

// 11. Determinism: identical seed and config produce identical race telemetry and finish metrics
do {
    let a = RaceSimulator.simulate(circuit: circuit, config: .boundedFair, playerBaseSpeed: 62.5, aiBaseSpeed: 60.0, seed: 2026)
    let b = RaceSimulator.simulate(circuit: circuit, config: .boundedFair, playerBaseSpeed: 62.5, aiBaseSpeed: 60.0, seed: 2026)
    check(a == b, "identical race seed and config must produce bit-for-bit identical telemetry")
}

// 12. Performance sanity: 50 full 3-lap races at 60 Hz finish fast and player wins all 50
do {
    let t0 = Date()
    var wins = 0
    for s in 1...50 {
        let r = RaceSimulator.simulate(circuit: circuit, config: .boundedFair, playerBaseSpeed: 62.5, aiBaseSpeed: 60.0, seed: UInt64(s * 131), sampleEverySteps: 60)
        if r.playerWon { wins += 1 }
    }
    let ms = Date().timeIntervalSince(t0) * 1000.0
    check(wins == 50 && ms < 250.0, "50 faster-player fair races should all be won by player in < 250ms, got \(ms)ms")
}

print("racing-ai-rubber-band: \(passedChecks) checks, all checks PASS")
