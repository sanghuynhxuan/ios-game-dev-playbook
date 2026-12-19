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

// 1. BigNum handles 1e500 * 1e500 == 1e1000 cleanly without .infinity or NaN
do {
    let a = BigNum(mantissa: 1.0, exponent: 500)
    let b = BigNum(mantissa: 1.0, exponent: 500)
    let prod = a * b
    let quot = prod / BigNum(mantissa: 2.0, exponent: 400)
    check(prod.mantissa.isFinite && prod.exponent == 1000 && abs(prod.mantissa - 1.0) < 1e-12 &&
          quot.exponent == 599 && abs(quot.mantissa - 5.0) < 1e-12,
          "BigNum must multiply/divide beyond IEEE-754 1e308 cleanly (prod=\(prod.formatted()), quot=\(quot.formatted()))")
}

// 2. Addition of distant exponents preserves larger value cleanly without loss or NaN
do {
    let huge = BigNum(mantissa: 4.2, exponent: 800)
    let tiny = BigNum(mantissa: 9.9, exponent: 100)
    let sum1 = huge + tiny
    let sum2 = tiny + huge
    let near = BigNum(mantissa: 1.5, exponent: 800) + BigNum(mantissa: 5.0, exponent: 799)
    check(sum1 == huge && sum2 == huge && near.exponent == 800 && abs(near.mantissa - 2.0) < 1e-12,
          "Addition of distant exponents must preserve larger operand and nearby exponents must add accurately")
}

// 3. Human formatting covers K / M / B / T and scientific notation
do {
    let fK = BigNum(1250.0).formatted()
    let fM = BigNum(4_800_000.0).formatted()
    let fB = BigNum(9_120_000_000.0).formatted()
    let fT = BigNum(3_450_000_000_000.0).formatted()
    let fSci = BigNum(mantissa: 3.1, exponent: 42).formatted()
    let fHuge = BigNum(mantissa: 1.0, exponent: 1000).formatted()
    check(fK == "1.25K" && fM == "4.80M" && fB == "9.12B" && fT == "3.45T" && fSci == "3.10e42" && fHuge == "1.00e1000",
          "Formatting mismatch: got \(fK), \(fM), \(fB), \(fT), \(fSci), \(fHuge)")
}

// 4. Closed-form buyMax matches iterative single-unit purchase loop exactly across multiple budgets and starting counts
var buyMaxVerifiedCases = 0
do {
    var allMatch = true
    let testBudgets: [Double] = [9.9, 10.0, 21.5, 500.0, 12_345.67, 1_000_000.0, 5e9]
    for startOwned: Int64 in [0, 5, 25] {
        for budgetVal in testBudgets {
            let gen = Generator(id: "mine", baseCost: BigNum(10.0), growthRate: 1.15, baseProductionPerSec: BigNum(2.5), owned: startOwned)
            let budget = BigNum(budgetVal)

            // Iterative ground truth
            var iterGen = gen
            var iterCurrency = budget
            var iterCount: Int64 = 0
            while iterCurrency >= iterGen.nextUnitCost {
                iterCurrency = iterCurrency - iterGen.nextUnitCost
                iterGen.owned += 1
                iterCount += 1
            }

            let (closedCount, closedCost) = gen.buyMax(currency: budget)
            if closedCount != iterCount || closedCost > budget {
                allMatch = false
                break
            }
            buyMaxVerifiedCases += 1
        }
    }
    check(allMatch && buyMaxVerifiedCases == 21,
          "Closed-form buyMax must match iterative purchase loop on all 21 cases")
}

// 5. Closed-form buyMax works at astronomical scale (1e600 currency) in O(1) time
var hugeBuyCount: Int64 = 0
do {
    let gen = Generator(id: "galaxy", baseCost: BigNum(10.0), growthRate: 1.15, baseProductionPerSec: BigNum(1.0), owned: 0)
    let budget = BigNum(mantissa: 1.0, exponent: 600)
    let (count, totalCost) = gen.buyMax(currency: budget)
    hugeBuyCount = count
    let nextTotalCost = gen.costForBulk(count: count + 1)
    check(count > 9000 && totalCost <= budget && nextTotalCost > budget,
          "Closed-form buyMax at 1e600 must be exact and overflow-free (count=\(count))")
}

// 6. Offline progress within the 2h full-efficiency knee awards exact linear production
let sim = OfflineProgressSimulator()
let prod = BigNum(mantissa: 2.5, exponent: 12) // 2.50T / sec
do {
    let res = sim.evaluate(productionPerSec: prod, lastSaveWallTime: 1000.0, currentWallTime: 4600.0) // 1 hour = 3600s
    let expected = prod * BigNum(3600.0)
    check(res.tamperFlag == .none && abs(res.effectiveSeconds - 3600.0) < 1e-9 && res.earned.approxEqual(expected),
          "1h offline progress within 2h knee must award exact linear production (eff=\(res.effectiveSeconds))")
}

// 7. Diminishing-return efficiency yields strictly less than linear past the 2h knee
var eff4h = 0.0
var eff8h = 0.0
do {
    let r4 = sim.evaluate(productionPerSec: prod, lastSaveWallTime: 0.0, currentWallTime: 4.0 * 3600.0)
    let r8 = sim.evaluate(productionPerSec: prod, lastSaveWallTime: 0.0, currentWallTime: 8.0 * 3600.0)
    eff4h = r4.effectiveSeconds
    eff8h = r8.effectiveSeconds
    // Analytic values: 4h -> 13164.6s (3.657h), 8h -> 21600.0s (6.000h)
    check(r4.effectiveSeconds > 2.0 * 3600.0 && r4.effectiveSeconds < 4.0 * 3600.0 &&
          abs(r8.effectiveSeconds - 6.0 * 3600.0) < 1e-6 &&
          r8.earned < prod * BigNum(8.0 * 3600.0),
          "Diminishing efficiency past 2h knee must yield strictly less than linear (4h->\(eff4h)s, 8h->\(eff8h)s)")
}

// 8. Offline duration above 8h hard cap clamps strictly to 8h cap
do {
    let r8 = sim.evaluate(productionPerSec: prod, lastSaveWallTime: 0.0, currentWallTime: 8.0 * 3600.0)
    let r24 = sim.evaluate(productionPerSec: prod, lastSaveWallTime: 0.0, currentWallTime: 24.0 * 3600.0)
    check(r24.tamperFlag == .none &&
          abs(r24.cappedElapsedSeconds - 8.0 * 3600.0) < 1e-9 &&
          r24.earned == r8.earned,
          "24h offline duration must cap identically to 8h hard cap")
}

// 9. Backward clock jump awards zero and flags .backwardClockJump
do {
    let res = sim.evaluate(productionPerSec: prod, lastSaveWallTime: 50_000.0, currentWallTime: 40_000.0)
    check(res.tamperFlag == .backwardClockJump && res.earned.isZero && res.effectiveSeconds == 0.0,
          "Backward clock jump must award 0 and flag tamper (flag=\(res.tamperFlag))")
}

// 10. Same-boot monotonic uptime mismatch detects wall-clock fast-forward and falls back to true monotonic delta
do {
    // Wall clock jumped +6h (21600s), but monotonic uptime only advanced 300s (5 minutes)
    let res = sim.evaluate(
        productionPerSec: prod,
        lastSaveWallTime: 1000.0,
        currentWallTime: 1000.0 + 21_600.0,
        lastMonotonicUptime: 500.0,
        currentMonotonicUptime: 800.0
    )
    check(res.tamperFlag == .monotonicClockMismatch &&
          abs(res.effectiveSeconds - 300.0) < 1e-9 &&
          res.earned.approxEqual(prod * BigNum(300.0)),
          "Monotonic mismatch must flag tamper and clamp to true monotonic elapsed 300s (got \(res.effectiveSeconds)s)")
}

// 11. Unverified huge forward jump (e.g. +1 year without server delta) flags tamper and strictly caps reward
do {
    let oneYear = 365.0 * 86400.0
    let res = sim.evaluate(productionPerSec: prod, lastSaveWallTime: 1_700_000_000.0, currentWallTime: 1_700_000_000.0 + oneYear)
    let trusted = sim.evaluate(
        productionPerSec: prod,
        lastSaveWallTime: 1_700_000_000.0,
        currentWallTime: 1_700_000_000.0 + oneYear,
        trustedServerDelta: 7200.0
    )
    check(res.tamperFlag == .suspiciousForwardJump &&
          res.cappedElapsedSeconds <= sim.config.quarantineCapSeconds &&
          res.effectiveSeconds < sim.config.hardCapSeconds &&
          trusted.tamperFlag == .none && abs(trusted.effectiveSeconds - 7200.0) < 1e-9,
          "Unverified +1y jump must flag and quarantine-cap; trusted server delta must override cleanly")
}

// 12. Determinism: identical economy & offline inputs yield bit-identical BigNum outputs
do {
    let g = Generator(id: "reactor", baseCost: BigNum(15.0), growthRate: 1.15, baseProductionPerSec: BigNum(4.2), owned: 42)
    let a = g.buyMax(currency: BigNum(mantissa: 7.5, exponent: 25))
    let b = g.buyMax(currency: BigNum(mantissa: 7.5, exponent: 25))
    let rA = sim.evaluate(productionPerSec: g.totalProductionPerSec, lastSaveWallTime: 0, currentWallTime: 18_000)
    let rB = sim.evaluate(productionPerSec: g.totalProductionPerSec, lastSaveWallTime: 0, currentWallTime: 18_000)
    check(a.count == b.count && a.totalCost == b.totalCost && rA.earned == rB.earned,
          "Economy calculations must be bit-for-bit deterministic")
}

print(String(format: "BigNum 1e500^2=%@ | buyMax(1e600)=%lld units | offline 4h->%.2fh, 8h->%.2fh (cap)",
             (BigNum(mantissa: 1, exponent: 500) * BigNum(mantissa: 1, exponent: 500)).formatted(),
             hugeBuyCount, eff4h / 3600.0, eff8h / 3600.0))
print("Passed \(checksPassed) checks - all checks PASS")
