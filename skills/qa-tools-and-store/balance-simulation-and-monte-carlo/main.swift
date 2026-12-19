import Foundation

var passedChecks = 0
var failedChecks = 0

func check(_ condition: Bool, _ label: String) {
    if condition {
        passedChecks += 1
        print("PASS: \(label)")
    } else {
        failedChecks += 1
        print("FAIL: \(label)")
    }
}

func formatDouble(_ v: Double, _ digits: Int = 4) -> String {
    String(format: "%.\(digits)f", v)
}

func writeDumpJSON(to path: String, dt: Double) throws {
    let baseCfg = BossEncounterConfig.baseline
    let sweepHPs: [Double] = [800, 875, 950, 1025, 1100, 1175, 1250, 1325, 1400]
    let sweep = BalanceMonteCarloEngine.sweep1D(
        labelPrefix: "enemyHP",
        parameterValues: sweepHPs,
        trialsPerPoint: 1_000,
        baseSeed: 0xB41A_CE01
    ) { hp, rng in
        var cfg = baseCfg
        cfg.enemyMaxHP = hp
        return simulateBossEncounter(config: cfg, dt: dt, rng: &rng)
    }

    let (baseSummary, baseDurations) = BalanceMonteCarloEngine.run(
        label: "Baseline v1.0",
        trials: 2_000,
        seed: 0x5EED_1001
    ) { rng in
        simulateBossEncounter(config: baseCfg, dt: dt, rng: &rng)
    }

    var regCfg = baseCfg
    regCfg.enemyAttackDamage *= 1.35
    let (regSummary, regDurations) = BalanceMonteCarloEngine.run(
        label: "Candidate (+35% Boss Damage)",
        trials: 2_000,
        seed: 0x5EED_2002
    ) { rng in
        simulateBossEncounter(config: regCfg, dt: dt, rng: &rng)
    }

    let report = BalanceMonteCarloEngine.compare(
        baseline: baseSummary,
        candidate: regSummary,
        tolerance: RegressionTolerance(
            maxWinRateDelta: 0.03,
            maxDurationP50RelativeDelta: 0.10,
            maxDurationP90RelativeDelta: 0.15,
            requireDisjointWilsonCI: true
        )
    )

    var lines: [String] = []
    lines.append("{")
    lines.append("  \"target_band\": [0.45, 0.55],")
    lines.append("  \"sweep\": [")
    for (idx, pt) in sweep.enumerated() {
        let comma = idx + 1 < sweep.count ? "," : ""
        let wr = pt.summary.winRate
        lines.append(
            "    {\"enemy_hp\": \(Int(pt.parameterValue)), \"trials\": \(pt.summary.trials), " +
            "\"wins\": \(pt.summary.wins), \"win_rate\": \(formatDouble(wr.proportion, 6)), " +
            "\"ci_low\": \(formatDouble(wr.lower, 6)), \"ci_high\": \(formatDouble(wr.upper, 6)), " +
            "\"p50_duration\": \(formatDouble(pt.summary.duration.p50, 4))}\(comma)"
        )
    }
    lines.append("  ],")

    func encodeRun(_ name: String, _ s: MonteCarloSummary, _ durs: [Double], trailingComma: Bool) {
        let durList = durs.map { String(format: "%.2f", $0) }.joined(separator: ",")
        let comma = trailingComma ? "," : ""
        lines.append("  \"\(name)\": {")
        lines.append("    \"label\": \"\(s.label)\",")
        lines.append("    \"trials\": \(s.trials),")
        lines.append("    \"wins\": \(s.wins),")
        lines.append("    \"win_rate\": \(formatDouble(s.winRate.proportion, 6)),")
        lines.append("    \"ci_low\": \(formatDouble(s.winRate.lower, 6)),")
        lines.append("    \"ci_high\": \(formatDouble(s.winRate.upper, 6)),")
        lines.append("    \"mean\": \(formatDouble(s.duration.mean, 4)),")
        lines.append("    \"std_dev\": \(formatDouble(s.duration.stdDev, 4)),")
        lines.append("    \"p10\": \(formatDouble(s.duration.p10, 4)),")
        lines.append("    \"p50\": \(formatDouble(s.duration.p50, 4)),")
        lines.append("    \"p90\": \(formatDouble(s.duration.p90, 4)),")
        lines.append("    \"p99\": \(formatDouble(s.duration.p99, 4)),")
        lines.append("    \"durations\": [\(durList)]")
        lines.append("  }\(comma)")
    }

    encodeRun("baseline", baseSummary, baseDurations, trailingComma: true)
    encodeRun("regressed", regSummary, regDurations, trailingComma: true)

    lines.append("  \"regression_report\": {")
    lines.append("    \"passed\": \(report.passed ? "true" : "false"),")
    lines.append("    \"win_rate_delta\": \(formatDouble(report.winRateDelta, 6)),")
    lines.append("    \"ci_overlaps\": \(report.wilsonCIOverlaps ? "true" : "false"),")
    lines.append("    \"p50_rel_delta\": \(formatDouble(report.durationP50RelativeDelta, 6)),")
    lines.append("    \"p90_rel_delta\": \(formatDouble(report.durationP90RelativeDelta, 6)),")
    lines.append("    \"alerts_count\": \(report.alerts.count)")
    lines.append("  }")
    lines.append("}")

    let json = lines.joined(separator: "\n") + "\n"
    try json.write(toFile: path, atomically: true, encoding: .utf8)
}

// Handle optional --dump <output.json> mode for render.py
let args = CommandLine.arguments
if args.count >= 3 && args[1] == "--dump" {
    do {
        try writeDumpJSON(to: args[2], dt: 0.25)
        print("dumped Monte Carlo chart data to \(args[2])")
        exit(0)
    } catch {
        fputs("dump error: \(error)\n", stderr)
        exit(1)
    }
}

let fixedDt = 0.25

// 1. Exact percentile calculation (p10, p50, p90, p99) and mean/stdDev on [1...101]
let known = (1...101).map { Double($0) }
let knownStats = BalanceStatistics.summarize(known)
check(
    abs(knownStats.mean - 51.0) < 1e-9 &&
    abs(knownStats.p10 - 11.0) < 1e-9 &&
    abs(knownStats.p50 - 51.0) < 1e-9 &&
    abs(knownStats.p90 - 91.0) < 1e-9 &&
    abs(knownStats.p99 - 100.0) < 1e-9 &&
    abs(knownStats.stdDev - sqrt(858.5)) < 1e-9,
    "exact p10/p50/p90/p99 and mean/stdDev on [1...101] (p10=\(knownStats.p10), p50=\(knownStats.p50), p90=\(knownStats.p90), p99=\(knownStats.p99))"
)

// 2. Wilson 95% CI on 50/100 matches analytic bounds [0.404, 0.596] within 1e-3
let w50 = BalanceStatistics.wilsonInterval(successes: 50, trials: 100)
check(
    abs(w50.lower - 0.4038315) < 1e-3 &&
    abs(w50.upper - 0.5961685) < 1e-3 &&
    abs(w50.proportion - 0.5) < 1e-12,
    "Wilson 95% CI on 50/100 = [\(formatDouble(w50.lower)), \(formatDouble(w50.upper))] matches [0.404, 0.596] within 1e-3"
)

// 3. Wilson CI on extremes 0/50 and 50/50 stays strictly in [0, 1] with non-zero width (unlike broken Wald)
let wZero = BalanceStatistics.wilsonInterval(successes: 0, trials: 50)
let wFull = BalanceStatistics.wilsonInterval(successes: 50, trials: 50)
let waldZero = BalanceStatistics.naiveWaldInterval(successes: 0, trials: 50)
let waldOne = BalanceStatistics.naiveWaldInterval(successes: 1, trials: 50)
check(
    wZero.lower >= 0.0 && wZero.upper > 0.05 && wZero.upper <= 1.0 &&
    wFull.lower >= 0.0 && wFull.lower < 0.95 && wFull.upper <= 1.0 &&
    (waldZero.upper - waldZero.lower) == 0.0 &&
    waldOne.lower < 0.0,
    "Wilson CI stays in [0, 1] at 0/50 [\(formatDouble(wZero.lower)), \(formatDouble(wZero.upper))] and 50/50 [\(formatDouble(wFull.lower)), \(formatDouble(wFull.upper))] while Wald collapses/overshoots (\(formatDouble(waldOne.lower)))"
)

// 4. Required sample size N scales ~4x when halving margin of error from 4% to 2%
let n4 = BalanceStatistics.requiredSampleSize(marginOfError: 0.04, expectedProportion: 0.5)
let n2 = BalanceStatistics.requiredSampleSize(marginOfError: 0.02, expectedProportion: 0.5)
let nLowP = BalanceStatistics.requiredSampleSize(marginOfError: 0.02, expectedProportion: 0.1)
let scaleRatio = Double(n2) / Double(n4)
check(
    n4 == 601 && n2 == 2401 && abs(scaleRatio - 4.0) < 0.01 && nLowP < n2,
    "sample-size estimator scales ~4x when halving MoE 4% -> 2% (N=\(n4) -> \(n2), ratio=\(formatDouble(scaleRatio, 3)); p=0.1 -> \(nLowP))"
)

// 5. 1D sensitivity sweep over enemyMaxHP monotonically lowers player win-rate
let baseConfig = BossEncounterConfig.baseline
let sweepValues: [Double] = [800, 900, 1000, 1100, 1200, 1300, 1400]
let sweepPoints = BalanceMonteCarloEngine.sweep1D(
    labelPrefix: "enemyHP",
    parameterValues: sweepValues,
    trialsPerPoint: 1_500,
    baseSeed: 0xAA00_0001
) { hp, rng in
    var cfg = baseConfig
    cfg.enemyMaxHP = hp
    return simulateBossEncounter(config: cfg, dt: fixedDt, rng: &rng)
}
var strictlyMonotonicDown = true
for i in 1..<sweepPoints.count {
    if sweepPoints[i].summary.winRate.proportion >= sweepPoints[i - 1].summary.winRate.proportion {
        strictlyMonotonicDown = false
    }
}
let firstWR = sweepPoints.first!.summary.winRate.proportion
let lastWR = sweepPoints.last!.summary.winRate.proportion
check(
    strictlyMonotonicDown && firstWR > 0.70 && lastWR < 0.30,
    "enemyHP sensitivity sweep monotonically lowers win-rate from \(formatDouble(firstWR * 100, 1))% (800 HP) to \(formatDouble(lastWR * 100, 1))% (1400 HP)"
)

// 6. Baseline boss encounter lands inside the 45% - 55% target balance band
let (baselineSummary, _) = BalanceMonteCarloEngine.run(
    label: "baseline_v1",
    trials: 2_500,
    seed: 0x1000_0001
) { rng in
    simulateBossEncounter(config: baseConfig, dt: fixedDt, rng: &rng)
}
check(
    baselineSummary.winRate.proportion >= 0.45 &&
    baselineSummary.winRate.proportion <= 0.55 &&
    baselineSummary.winRate.halfWidth < 0.025,
    "baseline encounter lands in 45%-55% balance band: \(formatDouble(baselineSummary.winRate.proportion * 100, 2))% [\(formatDouble(baselineSummary.winRate.lower * 100, 2))%, \(formatDouble(baselineSummary.winRate.upper * 100, 2))%], p50=\(formatDouble(baselineSummary.duration.p50, 2))s"
)

// 7. Regression gate passes identical baseline snapshot
let tolerance = RegressionTolerance(
    maxWinRateDelta: 0.03,
    maxDurationP50RelativeDelta: 0.10,
    maxDurationP90RelativeDelta: 0.15,
    requireDisjointWilsonCI: true
)
let sameReport = BalanceMonteCarloEngine.compare(
    baseline: baselineSummary,
    candidate: baselineSummary,
    tolerance: tolerance
)
check(
    sameReport.passed && sameReport.alerts.isEmpty && sameReport.wilsonCIOverlaps,
    "regression gate passes identical baseline with 0 alerts"
)

// 8. Regression gate passes equivalent build with a different RNG seed (no false positive from sampling noise)
let (altSeedSummary, _) = BalanceMonteCarloEngine.run(
    label: "baseline_v1_alt_seed",
    trials: 2_500,
    seed: 0x9999_7777
) { rng in
    simulateBossEncounter(config: baseConfig, dt: fixedDt, rng: &rng)
}
let altSeedReport = BalanceMonteCarloEngine.compare(
    baseline: baselineSummary,
    candidate: altSeedSummary,
    tolerance: tolerance
)
check(
    altSeedReport.passed && altSeedReport.wilsonCIOverlaps && altSeedReport.alerts.isEmpty,
    "regression gate passes equivalent build under new seed (delta=\(formatDouble(altSeedReport.winRateDelta * 100, 2)) pp, CI overlaps=\(altSeedReport.wilsonCIOverlaps))"
)

// 9. Regression gate flags accidental +35% enemy damage buff
var buffedEnemyCfg = baseConfig
buffedEnemyCfg.enemyAttackDamage *= 1.35
let (buffedSummary, _) = BalanceMonteCarloEngine.run(
    label: "candidate_enemy_dmg_plus35",
    trials: 2_500,
    seed: 0x2000_0002
) { rng in
    simulateBossEncounter(config: buffedEnemyCfg, dt: fixedDt, rng: &rng)
}
let buffReport = BalanceMonteCarloEngine.compare(
    baseline: baselineSummary,
    candidate: buffedSummary,
    tolerance: tolerance
)
check(
    !buffReport.passed &&
    !buffReport.wilsonCIOverlaps &&
    buffReport.winRateDelta < -0.15 &&
    buffReport.alerts.contains(where: { $0.metric == .winRate }),
    "regression gate flags +35% enemy damage buff (winRate \(formatDouble(baselineSummary.winRate.proportion * 100, 1))% -> \(formatDouble(buffedSummary.winRate.proportion * 100, 1))%, alerts=\(buffReport.alerts.count))"
)

// 10. Regression gate flags accidental -35% enemy damage nerf
var nerfedEnemyCfg = baseConfig
nerfedEnemyCfg.enemyAttackDamage *= 0.65
let (nerfedSummary, _) = BalanceMonteCarloEngine.run(
    label: "candidate_enemy_dmg_minus35",
    trials: 2_500,
    seed: 0x3000_0003
) { rng in
    simulateBossEncounter(config: nerfedEnemyCfg, dt: fixedDt, rng: &rng)
}
let nerfReport = BalanceMonteCarloEngine.compare(
    baseline: baselineSummary,
    candidate: nerfedSummary,
    tolerance: tolerance
)
check(
    !nerfReport.passed &&
    !nerfReport.wilsonCIOverlaps &&
    nerfReport.winRateDelta > 0.15 &&
    nerfReport.alerts.contains(where: { $0.metric == .winRate }),
    "regression gate flags -35% enemy damage nerf (winRate \(formatDouble(baselineSummary.winRate.proportion * 100, 1))% -> \(formatDouble(nerfedSummary.winRate.proportion * 100, 1))%, alerts=\(nerfReport.alerts.count))"
)

// 11. Seeded multi-trial runner is 100% deterministic
let (detA, durA) = BalanceMonteCarloEngine.run(
    label: "det_check",
    trials: 1_000,
    seed: 0xDEAD_BEEF_CAFE_0001
) { rng in
    simulateBossEncounter(config: baseConfig, dt: fixedDt, rng: &rng)
}
let (detB, durB) = BalanceMonteCarloEngine.run(
    label: "det_check",
    trials: 1_000,
    seed: 0xDEAD_BEEF_CAFE_0001
) { rng in
    simulateBossEncounter(config: baseConfig, dt: fixedDt, rng: &rng)
}
check(
    detA == detB && durA == durB,
    "seeded multi-trial runner is 100% bitwise deterministic across 1,000 trials"
)

// 12. Throughput benchmark: 10,000 Monte Carlo combat simulations (Apple Silicon laptop class)
let benchStart = DispatchTime.now().uptimeNanoseconds
let (benchSummary, _) = BalanceMonteCarloEngine.run(
    label: "bench_10k",
    trials: 10_000,
    seed: 0xBEEF_1000
) { rng in
    simulateBossEncounter(config: baseConfig, dt: fixedDt, rng: &rng)
}
let benchEnd = DispatchTime.now().uptimeNanoseconds
let elapsedMs = Double(benchEnd - benchStart) / 1_000_000.0
let runsPerSec = Double(benchSummary.trials) / max(1e-6, elapsedMs / 1000.0)
check(
    benchSummary.trials == 10_000 && elapsedMs < 5_000.0 && benchSummary.duration.p99 >= benchSummary.duration.p90,
    "10,000 Monte Carlo runs completed in \(formatDouble(elapsedMs, 2)) ms (~\(Int(runsPerSec)) runs/s, p50=\(formatDouble(benchSummary.duration.p50, 2))s, p99=\(formatDouble(benchSummary.duration.p99, 2))s)"
)

if failedChecks > 0 {
    print("\(passedChecks) passed, \(failedChecks) failed")
    exit(1)
}
print("Summary: \(passedChecks)/\(passedChecks) checks passed")
print("all checks PASS")
