import Foundation

// MARK: - Deterministic Seeded RNG (SplitMix64)

public struct SplitMix64 {
    public private(set) var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public static func mix(_ value: UInt64) -> UInt64 {
        var z = value &+ 0x9e3779b97f4a7c15
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    /// Uniform Double in [0, 1).
    public mutating func nextUnitDouble() -> Double {
        let bits = nextUInt64() >> 11
        return Double(bits) * (1.0 / Double(1 << 53))
    }

    /// Uniform Double in [lower, upper).
    public mutating func nextRange(_ lower: Double, _ upper: Double) -> Double {
        lower + (upper - lower) * nextUnitDouble()
    }

    /// Bernoulli draw with probability p in [0, 1].
    public mutating func nextBool(probability p: Double) -> Bool {
        if p <= 0.0 { return false }
        if p >= 1.0 { return true }
        return nextUnitDouble() < p
    }

    /// Standard Box-Muller Gaussian sample.
    public mutating func nextGaussian(mean: Double = 0.0, stdDev: Double = 1.0) -> Double {
        let u1 = max(1e-12, nextUnitDouble())
        let u2 = nextUnitDouble()
        let z0 = sqrt(-2.0 * log(u1)) * cos(2.0 * Double.pi * u2)
        return mean + z0 * stdDev
    }
}

// MARK: - Statistics & Confidence Intervals

public struct WilsonInterval: Equatable {
    public let successes: Int
    public let trials: Int
    public let proportion: Double
    public let lower: Double
    public let upper: Double
    public let zScore: Double

    public var width: Double { upper - lower }
    public var halfWidth: Double { 0.5 * (upper - lower) }

    public func overlaps(_ other: WilsonInterval) -> Bool {
        lower <= other.upper && other.lower <= upper
    }
}

public struct DistributionStats: Equatable {
    public let count: Int
    public let mean: Double
    public let stdDev: Double
    public let min: Double
    public let p10: Double
    public let p50: Double
    public let p90: Double
    public let p99: Double
    public let max: Double
}

public enum BalanceStatistics {
    /// Two-sided 95% confidence z-score (Phi^-1(0.975)).
    public static let z95: Double = 1.959963984540054

    /// Wilson score confidence interval for a binomial proportion.
    /// Remains strictly inside [0, 1] and preserves non-zero width at 0/n and n/n.
    public static func wilsonInterval(
        successes: Int,
        trials: Int,
        z: Double = z95
    ) -> WilsonInterval {
        precondition(trials > 0, "trials must be positive")
        precondition(successes >= 0 && successes <= trials, "successes must be in 0...trials")

        let n = Double(trials)
        let pHat = Double(successes) / n
        let z2 = z * z
        let denom = 1.0 + z2 / n
        let center = (pHat + z2 / (2.0 * n)) / denom
        let radical = sqrt((pHat * (1.0 - pHat)) / n + z2 / (4.0 * n * n))
        let margin = (z / denom) * radical

        let lower = Swift.max(0.0, center - margin)
        let upper = Swift.min(1.0, center + margin)
        return WilsonInterval(
            successes: successes,
            trials: trials,
            proportion: pHat,
            lower: lower,
            upper: upper,
            zScore: z
        )
    }

    /// Naive Wald interval included strictly for diagnostic comparison against Wilson.
    /// Collapses to zero width at 0/n or n/n and can overshoot [0, 1] near boundaries.
    public static func naiveWaldInterval(
        successes: Int,
        trials: Int,
        z: Double = z95
    ) -> (lower: Double, upper: Double) {
        precondition(trials > 0, "trials must be positive")
        let n = Double(trials)
        let pHat = Double(successes) / n
        let se = sqrt(pHat * (1.0 - pHat) / n)
        return (pHat - z * se, pHat + z * se)
    }

    /// Minimum trial count N required to achieve a target half-width margin of error.
    /// Uses the standard normal approximation N = ceil(z^2 * p * (1 - p) / E^2).
    public static func requiredSampleSize(
        marginOfError: Double,
        expectedProportion: Double = 0.5,
        z: Double = z95
    ) -> Int {
        precondition(marginOfError > 0.0 && marginOfError < 1.0, "marginOfError must be in (0, 1)")
        precondition(expectedProportion > 0.0 && expectedProportion < 1.0, "expectedProportion must be in (0, 1)")
        let numerator = z * z * expectedProportion * (1.0 - expectedProportion)
        return Int(ceil(numerator / (marginOfError * marginOfError)))
    }

    /// Linearly interpolated percentile (R-7 / NumPy default) on an already-sorted array.
    public static func percentile(sorted: [Double], q: Double) -> Double {
        precondition(!sorted.isEmpty, "cannot compute percentile of empty array")
        let clampedQ = Swift.max(0.0, Swift.min(1.0, q))
        if sorted.count == 1 { return sorted[0] }
        let pos = clampedQ * Double(sorted.count - 1)
        let lo = Int(floor(pos))
        let hi = Int(ceil(pos))
        let frac = pos - Double(lo)
        return sorted[lo] * (1.0 - frac) + sorted[hi] * frac
    }

    /// Computes exact mean, sample standard deviation, min/max, and p10/p50/p90/p99.
    public static func summarize(_ values: [Double]) -> DistributionStats {
        precondition(!values.isEmpty, "values must not be empty")
        let n = values.count
        var sum = 0.0
        for v in values { sum += v }
        let mean = sum / Double(n)

        var sqDiffSum = 0.0
        for v in values {
            let d = v - mean
            sqDiffSum += d * d
        }
        let variance = n > 1 ? (sqDiffSum / Double(n - 1)) : 0.0
        let sorted = values.sorted()

        return DistributionStats(
            count: n,
            mean: mean,
            stdDev: sqrt(variance),
            min: sorted[0],
            p10: percentile(sorted: sorted, q: 0.10),
            p50: percentile(sorted: sorted, q: 0.50),
            p90: percentile(sorted: sorted, q: 0.90),
            p99: percentile(sorted: sorted, q: 0.99),
            max: sorted[n - 1]
        )
    }
}

// MARK: - Monte Carlo Runner, Sweep & Regression Gate

public struct TrialOutcome: Equatable {
    public let won: Bool
    public let durationSeconds: Double
    public let remainingHealthRatio: Double
    public let score: Double

    public init(
        won: Bool,
        durationSeconds: Double,
        remainingHealthRatio: Double = 0.0,
        score: Double = 0.0
    ) {
        self.won = won
        self.durationSeconds = durationSeconds
        self.remainingHealthRatio = remainingHealthRatio
        self.score = score
    }
}

public struct MonteCarloSummary: Equatable {
    public let label: String
    public let seed: UInt64
    public let trials: Int
    public let wins: Int
    public let winRate: WilsonInterval
    public let duration: DistributionStats
    public let remainingHealth: DistributionStats
    public let score: DistributionStats
}

public struct SensitivityPoint: Equatable {
    public let parameterValue: Double
    public let summary: MonteCarloSummary
}

public struct RegressionTolerance: Equatable {
    public let maxWinRateDelta: Double
    public let maxDurationP50RelativeDelta: Double
    public let maxDurationP90RelativeDelta: Double
    public let requireDisjointWilsonCI: Bool

    public init(
        maxWinRateDelta: Double = 0.03,
        maxDurationP50RelativeDelta: Double = 0.10,
        maxDurationP90RelativeDelta: Double = 0.15,
        requireDisjointWilsonCI: Bool = true
    ) {
        self.maxWinRateDelta = maxWinRateDelta
        self.maxDurationP50RelativeDelta = maxDurationP50RelativeDelta
        self.maxDurationP90RelativeDelta = maxDurationP90RelativeDelta
        self.requireDisjointWilsonCI = requireDisjointWilsonCI
    }
}

public enum RegressionMetric: String, Equatable {
    case winRate = "win_rate"
    case durationP50 = "duration_p50"
    case durationP90 = "duration_p90"
}

public struct RegressionAlert: Equatable {
    public let metric: RegressionMetric
    public let baselineValue: Double
    public let candidateValue: Double
    public let delta: Double
    public let detail: String
}

public struct RegressionReport: Equatable {
    public let baselineLabel: String
    public let candidateLabel: String
    public let passed: Bool
    public let winRateDelta: Double
    public let wilsonCIOverlaps: Bool
    public let durationP50RelativeDelta: Double
    public let durationP90RelativeDelta: Double
    public let alerts: [RegressionAlert]
}

public enum BalanceMonteCarloEngine {
    /// Runs `trials` independent seeded executions of `simulate`.
    /// Each trial receives a deterministically mixed SplitMix64 instance keyed by (seed, trialIndex).
    public static func run(
        label: String,
        trials: Int,
        seed: UInt64,
        zScore: Double = BalanceStatistics.z95,
        simulate: (inout SplitMix64) -> TrialOutcome
    ) -> (summary: MonteCarloSummary, durations: [Double]) {
        precondition(trials > 0, "trials must be positive")

        var wins = 0
        var durations: [Double] = []
        var healthRatios: [Double] = []
        var scores: [Double] = []
        durations.reserveCapacity(trials)
        healthRatios.reserveCapacity(trials)
        scores.reserveCapacity(trials)

        for i in 0..<trials {
            let trialSeed = SplitMix64.mix(seed ^ (UInt64(i &+ 1) &* 0x9e3779b97f4a7c15))
            var rng = SplitMix64(seed: trialSeed)
            let outcome = simulate(&rng)
            if outcome.won { wins += 1 }
            durations.append(outcome.durationSeconds)
            healthRatios.append(outcome.remainingHealthRatio)
            scores.append(outcome.score)
        }

        let summary = MonteCarloSummary(
            label: label,
            seed: seed,
            trials: trials,
            wins: wins,
            winRate: BalanceStatistics.wilsonInterval(successes: wins, trials: trials, z: zScore),
            duration: BalanceStatistics.summarize(durations),
            remainingHealth: BalanceStatistics.summarize(healthRatios),
            score: BalanceStatistics.summarize(scores)
        )
        return (summary, durations)
    }

    /// Runs a 1D parameter sensitivity sweep across `parameterValues`.
    public static func sweep1D(
        labelPrefix: String,
        parameterValues: [Double],
        trialsPerPoint: Int,
        baseSeed: UInt64,
        zScore: Double = BalanceStatistics.z95,
        simulate: (Double, inout SplitMix64) -> TrialOutcome
    ) -> [SensitivityPoint] {
        var points: [SensitivityPoint] = []
        points.reserveCapacity(parameterValues.count)

        for (idx, param) in parameterValues.enumerated() {
            let pointSeed = SplitMix64.mix(baseSeed &+ UInt64(idx &+ 1) &* 0xd6e8feb86659fd93)
            let (summary, _) = run(
                label: "\(labelPrefix)=\(String(format: "%.2f", param))",
                trials: trialsPerPoint,
                seed: pointSeed,
                zScore: zScore
            ) { rng in
                simulate(param, &rng)
            }
            points.append(SensitivityPoint(parameterValue: param, summary: summary))
        }
        return points
    }

    /// Evaluates candidate build summary against a baseline snapshot.
    /// Emits PASS when no statistically significant shift exceeds tolerance.
    public static func compare(
        baseline: MonteCarloSummary,
        candidate: MonteCarloSummary,
        tolerance: RegressionTolerance = RegressionTolerance()
    ) -> RegressionReport {
        var alerts: [RegressionAlert] = []

        let winDelta = candidate.winRate.proportion - baseline.winRate.proportion
        let ciOverlaps = candidate.winRate.overlaps(baseline.winRate)
        let significantWinShift = (!tolerance.requireDisjointWilsonCI || !ciOverlaps)
            && abs(winDelta) > tolerance.maxWinRateDelta

        if significantWinShift {
            let detail = String(
                format: "win rate shifted by %+.2f pp (%.2f%% -> %.2f%%, disjoint Wilson 95%% CIs)",
                winDelta * 100.0,
                baseline.winRate.proportion * 100.0,
                candidate.winRate.proportion * 100.0
            )
            alerts.append(RegressionAlert(
                metric: .winRate,
                baselineValue: baseline.winRate.proportion,
                candidateValue: candidate.winRate.proportion,
                delta: winDelta,
                detail: detail
            ))
        }

        let baseP50 = max(1e-9, baseline.duration.p50)
        let p50RelDelta = (candidate.duration.p50 - baseline.duration.p50) / baseP50
        if abs(p50RelDelta) > tolerance.maxDurationP50RelativeDelta {
            let detail = String(
                format: "median duration p50 shifted by %+.1f%% (%.2fs -> %.2fs)",
                p50RelDelta * 100.0,
                baseline.duration.p50,
                candidate.duration.p50
            )
            alerts.append(RegressionAlert(
                metric: .durationP50,
                baselineValue: baseline.duration.p50,
                candidateValue: candidate.duration.p50,
                delta: p50RelDelta,
                detail: detail
            ))
        }

        let baseP90 = max(1e-9, baseline.duration.p90)
        let p90RelDelta = (candidate.duration.p90 - baseline.duration.p90) / baseP90
        if abs(p90RelDelta) > tolerance.maxDurationP90RelativeDelta {
            let detail = String(
                format: "tail duration p90 shifted by %+.1f%% (%.2fs -> %.2fs)",
                p90RelDelta * 100.0,
                baseline.duration.p90,
                candidate.duration.p90
            )
            alerts.append(RegressionAlert(
                metric: .durationP90,
                baselineValue: baseline.duration.p90,
                candidateValue: candidate.duration.p90,
                delta: p90RelDelta,
                detail: detail
            ))
        }

        return RegressionReport(
            baselineLabel: baseline.label,
            candidateLabel: candidate.label,
            passed: alerts.isEmpty,
            winRateDelta: winDelta,
            wilsonCIOverlaps: ciOverlaps,
            durationP50RelativeDelta: p50RelDelta,
            durationP90RelativeDelta: p90RelDelta,
            alerts: alerts
        )
    }
}

// MARK: - Reference Fixed-Timestep Boss Combat Simulation

public struct BossEncounterConfig: Equatable {
    public var playerMaxHP: Double
    public var playerBaseDPS: Double
    public var playerCritChance: Double
    public var playerCritMultiplier: Double
    public var playerDodgeChance: Double
    public var playerHealCooldown: Double
    public var playerHealAmount: Double

    public var enemyMaxHP: Double
    public var enemyAttackDamage: Double
    public var enemyAttackInterval: Double
    public var enemyEnrageTime: Double
    public var enemyEnrageMultiplier: Double
    public var maxFightSeconds: Double

    public static let baseline = BossEncounterConfig(
        playerMaxHP: 460.0,
        playerBaseDPS: 34.0,
        playerCritChance: 0.24,
        playerCritMultiplier: 2.10,
        playerDodgeChance: 0.20,
        playerHealCooldown: 11.0,
        playerHealAmount: 95.0,
        enemyMaxHP: 1100.0,
        enemyAttackDamage: 71.0,
        enemyAttackInterval: 2.25,
        enemyEnrageTime: 30.0,
        enemyEnrageMultiplier: 1.45,
        maxFightSeconds: 90.0
    )
}

/// Deterministic fixed-timestep combat trial using explicit `dt`.
public func simulateBossEncounter(
    config: BossEncounterConfig,
    dt: Double,
    rng: inout SplitMix64
) -> TrialOutcome {
    precondition(dt > 0.0, "dt must be positive")

    var playerHP = config.playerMaxHP
    var enemyHP = config.enemyMaxHP
    var elapsed = 0.0
    let playerAttackInterval = 0.85
    var playerSwingTimer = playerAttackInterval * rng.nextRange(0.4, 1.0)
    var enemySwingTimer = config.enemyAttackInterval * rng.nextRange(0.70, 1.15)
    var healCooldownRemaining = 0.0
    // Per-run encounter tempo factor models boss movement/downtime variance
    let encounterTempo = max(0.75, min(1.30, rng.nextGaussian(mean: 1.0, stdDev: 0.11)))

    while playerHP > 0.0 && enemyHP > 0.0 && elapsed < config.maxFightSeconds {
        elapsed += dt

        // Player discrete melee/ability swing with crit variance
        playerSwingTimer -= dt
        if playerSwingTimer <= 0.0 {
            playerSwingTimer += playerAttackInterval * rng.nextRange(0.85, 1.15)
            var dmg = config.playerBaseDPS * playerAttackInterval * encounterTempo * rng.nextRange(0.72, 1.28)
            if rng.nextBool(probability: config.playerCritChance) {
                dmg *= config.playerCritMultiplier
            }
            enemyHP -= dmg
            if enemyHP <= 0.0 { break }
        }

        // Player defensive heal when below 65% HP
        healCooldownRemaining = max(0.0, healCooldownRemaining - dt)
        if healCooldownRemaining <= 0.0 && playerHP < config.playerMaxHP * 0.65 {
            let heal = config.playerHealAmount * rng.nextRange(0.88, 1.12)
            playerHP = min(config.playerMaxHP, playerHP + heal)
            healCooldownRemaining = config.playerHealCooldown
        }

        // Boss swing with dodge check and late-fight enrage scaling
        enemySwingTimer -= dt
        if enemySwingTimer <= 0.0 {
            enemySwingTimer += config.enemyAttackInterval * rng.nextRange(0.85, 1.15)
            if !rng.nextBool(probability: config.playerDodgeChance) {
                let enrageScale = elapsed >= config.enemyEnrageTime ? config.enemyEnrageMultiplier : 1.0
                let hit = config.enemyAttackDamage * enrageScale * rng.nextRange(0.78, 1.26)
                playerHP -= hit
            }
        }
    }

    let won = enemyHP <= 0.0 && playerHP > 0.0
    let hpRatio = max(0.0, playerHP / config.playerMaxHP)
    let speedBonus = max(0.0, config.maxFightSeconds - elapsed) * 10.0
    let score = won ? (1000.0 + hpRatio * 500.0 + speedBonus) : (max(0.0, 1.0 - enemyHP / config.enemyMaxHP) * 400.0)
    return TrialOutcome(
        won: won,
        durationSeconds: elapsed,
        remainingHealthRatio: hpRatio,
        score: score
    )
}
