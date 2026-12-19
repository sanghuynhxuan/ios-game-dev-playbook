import Foundation

var passedChecks = 0
var failedChecks = 0

func check(_ condition: Bool, _ message: String) {
    if condition {
        passedChecks += 1
    } else {
        failedChecks += 1
        print("FAIL: \(message)")
    }
}

func makeStandardEngine() -> ABTestEngine {
    var engine = ABTestEngine()

    try! engine.registerLayer(MutualExclusionLayer(
        id: "monetization_layer",
        salt: "layer_salt_2026",
        slots: [
            LayerSlot(experimentId: "store_bundle_price", range: 0..<5_000),
            LayerSlot(experimentId: "battlepass_tier_offer", range: 5_000..<10_000),
        ]
    ))

    try! engine.registerExperiment(ExperimentConfig(
        id: "onboarding_hud_v2",
        salt: "salt_hud_a1",
        controlVariantId: "control",
        variants: [
            Variant(id: "control", weightBps: 5_000),
            Variant(id: "streamlined", weightBps: 5_000),
        ],
        allocationBps: 10_000
    ))

    try! engine.registerExperiment(ExperimentConfig(
        id: "daily_reward_curve",
        salt: "salt_daily_b2",
        controlVariantId: "control",
        variants: [
            Variant(id: "control", weightBps: 7_000),
            Variant(id: "frontloaded", weightBps: 2_000),
            Variant(id: "streak_bonus", weightBps: 1_000),
        ],
        allocationBps: 10_000
    ))

    try! engine.registerExperiment(ExperimentConfig(
        id: "matchmaking_skill_band",
        salt: "salt_mm_c3",
        controlVariantId: "holdout",
        variants: [
            Variant(id: "holdout", weightBps: 1_000),
            Variant(id: "tight_band", weightBps: 9_000),
        ],
        allocationBps: 10_000
    ))

    try! engine.registerExperiment(ExperimentConfig(
        id: "store_bundle_price",
        salt: "salt_store_m1",
        controlVariantId: "price_default",
        variants: [
            Variant(id: "price_default", weightBps: 5_000),
            Variant(id: "price_discount", weightBps: 5_000),
        ],
        allocationBps: 10_000,
        layerId: "monetization_layer"
    ))

    try! engine.registerExperiment(ExperimentConfig(
        id: "battlepass_tier_offer",
        salt: "salt_bp_m2",
        controlVariantId: "bp_standard",
        variants: [
            Variant(id: "bp_standard", weightBps: 5_000),
            Variant(id: "bp_plus", weightBps: 5_000),
        ],
        allocationBps: 10_000,
        layerId: "monetization_layer"
    ))

    return engine
}

let engine = makeStandardEngine()
let userCount = 100_000

// 1. Same userId + experimentId always returns identical variant
do {
    var stable = true
    for i in 0..<2_000 {
        let uid = "player_\(i)"
        let a = engine.assign(experimentId: "onboarding_hud_v2", userId: uid)
        let b = engine.assign(experimentId: "onboarding_hud_v2", userId: uid)
        if a != b || a == nil {
            stable = false
            break
        }
    }
    check(stable, "same userId + experimentId always returns identical variant")
}

// 2. Different experiments with different salts are statistically independent
var independenceChi2 = 0.0
do {
    var eng = makeStandardEngine()
    try! eng.registerExperiment(ExperimentConfig(
        id: "boss_hp_tuning",
        salt: "salt_boss_x9",
        controlVariantId: "control",
        variants: [
            Variant(id: "control", weightBps: 5_000),
            Variant(id: "tuned", weightBps: 5_000),
        ],
        allocationBps: 10_000
    ))
    var cells = [0, 0, 0, 0] // (0,0), (0,1), (1,0), (1,1)
    let n = 50_000
    for i in 0..<n {
        let uid = "indep_\(i)"
        let v1 = eng.assign(experimentId: "onboarding_hud_v2", userId: uid)!.variantId == "streamlined" ? 1 : 0
        let v2 = eng.assign(experimentId: "boss_hp_tuning", userId: uid)!.variantId == "tuned" ? 1 : 0
        cells[v1 * 2 + v2] += 1
    }
    let res = chiSquaredGoodnessOfFit(observed: cells, weightsBps: [2_500, 2_500, 2_500, 2_500])
    independenceChi2 = res.chiSquared
    check(res.chiSquared < 7.815 && res.pValue > 0.05, "different salts are statistically independent (chi2=\(String(format: "%.3f", res.chiSquared)))")
}

// 3. 50/50 split over 100k users passes chi-squared p > 0.05 uniformity test
var counts5050 = [0, 0]
var chi5050 = ChiSquaredResult(chiSquared: 0, degreesOfFreedom: 1, pValue: 1)
do {
    for i in 0..<userCount {
        let uid = "user_\(i)"
        let r = engine.assign(experimentId: "onboarding_hud_v2", userId: uid)!
        if r.variantId == "control" { counts5050[0] += 1 } else { counts5050[1] += 1 }
    }
    chi5050 = chiSquaredGoodnessOfFit(observed: counts5050, weightsBps: [5_000, 5_000])
    check(
        chi5050.chiSquared < 3.841 && chi5050.pValue > 0.05,
        "50/50 split over 100k users passes chi-squared p>0.05 (chi2=\(String(format: "%.3f", chi5050.chiSquared)), p=\(String(format: "%.3f", chi5050.pValue)))"
    )
}

// 4. 70/20/10 weighted split matches targets within 0.5% and passes chi-squared
var counts702010 = [0, 0, 0]
var chi702010 = ChiSquaredResult(chiSquared: 0, degreesOfFreedom: 2, pValue: 1)
do {
    for i in 0..<userCount {
        let uid = "user_\(i)"
        let r = engine.assign(experimentId: "daily_reward_curve", userId: uid)!
        switch r.variantId {
        case "control": counts702010[0] += 1
        case "frontloaded": counts702010[1] += 1
        case "streak_bonus": counts702010[2] += 1
        default: break
        }
    }
    chi702010 = chiSquaredGoodnessOfFit(observed: counts702010, weightsBps: [7_000, 2_000, 1_000])
    let p0 = Double(counts702010[0]) / Double(userCount)
    let p1 = Double(counts702010[1]) / Double(userCount)
    let p2 = Double(counts702010[2]) / Double(userCount)
    let withinTol = abs(p0 - 0.70) < 0.005 && abs(p1 - 0.20) < 0.005 && abs(p2 - 0.10) < 0.005
    check(
        withinTol && chi702010.chiSquared < 5.991 && chi702010.pValue > 0.05,
        "70/20/10 split within 0.5% and passes chi-squared (chi2=\(String(format: "%.3f", chi702010.chiSquared)), p=\(String(format: "%.3f", chi702010.pValue)))"
    )
}

// 5. Holdout 10% / 90% matches target within 0.5%
do {
    var holdout = 0
    for i in 0..<userCount {
        let r = engine.assign(experimentId: "matchmaking_skill_band", userId: "user_\(i)")!
        if r.variantId == "holdout" { holdout += 1 }
    }
    let frac = Double(holdout) / Double(userCount)
    check(abs(frac - 0.10) < 0.005, "10% holdout group matches target within 0.5% (got \(String(format: "%.3f", frac * 100))%)")
}

// 6. Monotonic ramp 10% -> 20% -> 50% -> 100% preserves every previously enrolled user (0% churn)
struct RampStage {
    let pct: Int
    let controlCount: Int
    let treatmentCount: Int
    let retainedFromPrevious: Int
    let newlyEnrolled: Int
    let reassignedCount: Int
}
var rampStages: [RampStage] = []
do {
    var rampEngine = makeStandardEngine()
    let levels = [10, 20, 50, 100]
    var previousAssigned: [String: String] = [:]
    var totalReassigned = 0
    var totalDropped = 0

    for pct in levels {
        rampEngine.updateAllocation(experimentId: "onboarding_hud_v2", allocationBps: pct * 100)
        var cCount = 0
        var tCount = 0
        var retained = 0
        var newly = 0
        var reassignedAtStage = 0
        var nextAssigned: [String: String] = [:]
        nextAssigned.reserveCapacity(userCount)

        for i in 0..<userCount {
            let uid = "user_\(i)"
            let r = rampEngine.assign(experimentId: "onboarding_hud_v2", userId: uid)!
            if r.status == .enrolled {
                nextAssigned[uid] = r.variantId
                if r.variantId == "control" { cCount += 1 } else { tCount += 1 }
                if let prev = previousAssigned[uid] {
                    if prev == r.variantId {
                        retained += 1
                    } else {
                        reassignedAtStage += 1
                        totalReassigned += 1
                    }
                } else {
                    newly += 1
                }
            } else if previousAssigned[uid] != nil {
                totalDropped += 1
            }
        }
        rampStages.append(RampStage(
            pct: pct,
            controlCount: cCount,
            treatmentCount: tCount,
            retainedFromPrevious: retained,
            newlyEnrolled: newly,
            reassignedCount: reassignedAtStage
        ))
        previousAssigned = nextAssigned
    }

    let r20 = rampStages[1]
    let r50 = rampStages[2]
    let enroll20Pct = Double(r20.controlCount + r20.treatmentCount) / Double(userCount)
    let enroll50Pct = Double(r50.controlCount + r50.treatmentCount) / Double(userCount)
    check(
        totalReassigned == 0 && totalDropped == 0 && abs(enroll20Pct - 0.20) < 0.005 && abs(enroll50Pct - 0.50) < 0.005,
        "ramping 10% -> 20% -> 50% -> 100% preserves 100% of previously enrolled users with 0 churn"
    )
}

// 7. Ramp-down 50% -> 20% keeps every still-enrolled user in their original variant
do {
    var rampEngine = makeStandardEngine()
    rampEngine.updateAllocation(experimentId: "onboarding_hud_v2", allocationBps: 5_000)
    var at50: [String: String] = [:]
    for i in 0..<10_000 {
        let uid = "down_\(i)"
        let r = rampEngine.assign(experimentId: "onboarding_hud_v2", userId: uid)!
        if r.status == .enrolled { at50[uid] = r.variantId }
    }
    rampEngine.updateAllocation(experimentId: "onboarding_hud_v2", allocationBps: 2_000)
    var flipped = 0
    var stillEnrolled = 0
    for i in 0..<10_000 {
        let uid = "down_\(i)"
        let r = rampEngine.assign(experimentId: "onboarding_hud_v2", userId: uid)!
        if r.status == .enrolled {
            stillEnrolled += 1
            if at50[uid] != r.variantId { flipped += 1 }
        }
    }
    check(flipped == 0 && stillEnrolled > 1_800 && stillEnrolled < 2_200, "ramp-down 50% -> 20% preserves exact variant for all remaining users")
}

// 8. Mutual-exclusion layer guarantees 0 collisions across overlapping monetization experiments
var layerStoreCount = 0
var layerBpCount = 0
do {
    var collisions = 0
    let n = 20_000
    for i in 0..<n {
        let uid = "payer_\(i)"
        let r1 = engine.assign(experimentId: "store_bundle_price", userId: uid)!
        let r2 = engine.assign(experimentId: "battlepass_tier_offer", userId: uid)!
        if r1.isActiveExperimentMember && r2.isActiveExperimentMember {
            collisions += 1
        }
        if r1.isActiveExperimentMember { layerStoreCount += 1 }
        if r2.isActiveExperimentMember { layerBpCount += 1 }
    }
    check(
        collisions == 0 && (layerStoreCount + layerBpCount) == n && abs(Double(layerStoreCount) / Double(n) - 0.5) < 0.015,
        "mutual-exclusion layer assigns each player to at most one monetization experiment (0 collisions)"
    )
}

// 9. Kill-switch disables experiment cleanly and falls back to control without logging exposure
do {
    var eng = makeStandardEngine()
    eng.setEnabled(experimentId: "onboarding_hud_v2", enabled: false)
    var allControl = true
    for i in 0..<500 {
        let r = eng.assignAndTrack(experimentId: "onboarding_hud_v2", userId: "ks_\(i)", sessionId: "sess_1", timestamp: Double(i))!
        if r.variantId != "control" || r.status != .disabledKillSwitch {
            allControl = false
            break
        }
    }
    check(allControl && eng.exposureTracker.events.isEmpty, "kill-switch falls back cleanly to control and suppresses exposures")
}

// 10. Exposure deduplication logs first exposure once per session and refreshes on new session
do {
    var eng = makeStandardEngine()
    for step in 0..<25 {
        _ = eng.assignAndTrack(experimentId: "onboarding_hud_v2", userId: "dedup_user", sessionId: "sess_A", timestamp: Double(step))
    }
    let afterSessA = eng.exposureTracker.events.count
    _ = eng.assignAndTrack(experimentId: "onboarding_hud_v2", userId: "dedup_user", sessionId: "sess_B", timestamp: 100.0)
    let afterSessB = eng.exposureTracker.events.count
    check(afterSessA == 1 && afterSessB == 2, "exposure deduplication logs once per session")
}

// 11. Invalid experiment weights and overlapping layer slots are rejected
do {
    var eng = ABTestEngine()
    var badExpRejected = false
    do {
        try eng.registerExperiment(ExperimentConfig(
            id: "bad_weights",
            salt: "s",
            controlVariantId: "a",
            variants: [Variant(id: "a", weightBps: 5_000), Variant(id: "b", weightBps: 4_000)]
        ))
    } catch EngineConfigError.invalidExperiment("bad_weights") {
        badExpRejected = true
    } catch {}

    var badLayerRejected = false
    do {
        try eng.registerLayer(MutualExclusionLayer(
            id: "overlap_layer",
            salt: "ls",
            slots: [
                LayerSlot(experimentId: "e1", range: 0..<6_000),
                LayerSlot(experimentId: "e2", range: 5_000..<10_000),
            ]
        ))
    } catch EngineConfigError.invalidLayer("overlap_layer") {
        badLayerRejected = true
    } catch {}

    check(badExpRejected && badLayerRejected, "invalid weights and overlapping layer slots rejected")
}

// 12. Determinism + lookup speed benchmark (100k assignments)
var benchMs = 0.0
var benchPerSec = 0.0
do {
    func runSweep() -> ([String], [ExposureEvent]) {
        var e = makeStandardEngine()
        var variants: [String] = []
        variants.reserveCapacity(1_000)
        for i in 0..<1_000 {
            let r = e.assignAndTrack(experimentId: "daily_reward_curve", userId: "det_\(i)", sessionId: "s1", timestamp: Double(i))!
            variants.append(r.variantId)
        }
        return (variants, e.exposureTracker.events)
    }
    let (vA, eA) = runSweep()
    let (vB, eB) = runSweep()
    check(vA == vB && eA == eB && eA.count == 1_000, "bucketing and exposure tracking are bit-identical across runs")

    let t0 = ProcessInfo.processInfo.systemUptime
    var checksum = 0
    for i in 0..<100_000 {
        let r = engine.assign(experimentId: "daily_reward_curve", userId: "user_\(i)")!
        checksum &+= r.variantBps
    }
    let dt = max(1e-6, ProcessInfo.processInfo.systemUptime - t0)
    benchMs = dt * 1000.0
    benchPerSec = 100_000.0 / dt
    if checksum == -1 { print("unreachable") }
}

// Optional --dump <json_path> for render.py
let args = CommandLine.arguments
if let idx = args.firstIndex(of: "--dump"), idx + 1 < args.count {
    let outPath = args[idx + 1]
    var rampArray: [[String: Any]] = []
    for st in rampStages {
        rampArray.append([
            "pct": st.pct,
            "control": st.controlCount,
            "treatment": st.treatmentCount,
            "retained": st.retainedFromPrevious,
            "newly_enrolled": st.newlyEnrolled,
            "reassigned": st.reassignedCount,
        ])
    }
    let payload: [String: Any] = [
        "user_count": userCount,
        "split_50_50": [
            "labels": ["control", "streamlined"],
            "observed": counts5050,
            "expected": [50_000, 50_000],
            "chi2": chi5050.chiSquared,
            "p_value": chi5050.pValue,
        ],
        "split_70_20_10": [
            "labels": ["control", "frontloaded", "streak_bonus"],
            "observed": counts702010,
            "expected": [70_000, 20_000, 10_000],
            "chi2": chi702010.chiSquared,
            "p_value": chi702010.pValue,
        ],
        "ramp": rampArray,
    ]
    let jsonData = try! JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    try! jsonData.write(to: URL(fileURLWithPath: outPath))
}

print(String(
    format: "metrics: split5050=%d/%d(chi2=%.3f,p=%.3f) split702010=%d/%d/%d(chi2=%.3f,p=%.3f) indep_chi2=%.3f layer20k=%d/%d bench_100k=%.2fms(%.0f/s)",
    counts5050[0], counts5050[1], chi5050.chiSquared, chi5050.pValue,
    counts702010[0], counts702010[1], counts702010[2], chi702010.chiSquared, chi702010.pValue,
    independenceChi2, layerStoreCount, layerBpCount, benchMs, benchPerSec
))
print("checks: \(passedChecks) passed, \(failedChecks) failed")
if failedChecks > 0 {
    exit(1)
}
print("all checks PASS")
