import Foundation

// MARK: - Deterministic RNG

public struct SplitMix64 {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    /// Deterministic uniform value in [-1, 1].
    public mutating func nextSignedUnit() -> Double {
        let u = Double(nextUInt64() >> 11) / Double(1 << 53)
        return u * 2.0 - 1.0
    }
}

// MARK: - Rubber-Band Configuration

public enum RubberBandPolicy: String, Codable {
    case none = "none"
    case uncapped = "uncapped"
    case boundedFair = "bounded_fair"
}

public struct RubberBandConfig: Equatable {
    public var policy: RubberBandPolicy
    public var minScale: Double          // Lower pace rail when AI leads (e.g. 0.90)
    public var maxScale: Double          // Upper pace rail when AI trails (e.g. 1.08)
    public var deadbandMeters: Double    // Natural racing zone around +/- deadband (e.g. 5.0 m)
    public var rampSpanMeters: Double    // Distance past deadband to reach full rail (e.g. 45.0 m)
    public var taperStartProgress: Double // Race progress [0,1] where final boost taper begins (0.85)
    public var taperZeroProgress: Double  // Race progress [0,1] where boost reaches exactly 0 (0.95 = last 15% of lap 3)

    public init(
        policy: RubberBandPolicy,
        minScale: Double = 0.90,
        maxScale: Double = 1.08,
        deadbandMeters: Double = 5.0,
        rampSpanMeters: Double = 45.0,
        taperStartProgress: Double = 0.85,
        taperZeroProgress: Double = 0.95
    ) {
        self.policy = policy
        self.minScale = minScale
        self.maxScale = maxScale
        self.deadbandMeters = deadbandMeters
        self.rampSpanMeters = rampSpanMeters
        self.taperStartProgress = taperStartProgress
        self.taperZeroProgress = taperZeroProgress
    }

    public static let noRubberBand = RubberBandConfig(
        policy: .none,
        minScale: 1.0,
        maxScale: 1.0,
        deadbandMeters: 0.0,
        rampSpanMeters: 1.0,
        taperStartProgress: 1.0,
        taperZeroProgress: 1.0
    )

    public static let uncappedAggressive = RubberBandConfig(
        policy: .uncapped,
        minScale: 0.65,
        maxScale: 1.45,
        deadbandMeters: 0.0,
        rampSpanMeters: 35.0,
        taperStartProgress: 1.0,
        taperZeroProgress: 1.0
    )

    public static let boundedFair = RubberBandConfig(
        policy: .boundedFair,
        minScale: 0.90,
        maxScale: 1.08,
        deadbandMeters: 5.0,
        rampSpanMeters: 45.0,
        taperStartProgress: 0.85,
        taperZeroProgress: 0.95
    )

    @inline(__always)
    private static func smoothstep(_ t: Double) -> Double {
        let c = min(1.0, max(0.0, t))
        return c * c * (3.0 - 2.0 * c)
    }

    /// Computes AI pace multiplier given signed gap (`aiDistance - playerDistance`, in meters)
    /// and normalized race progress (`[0, 1]` along all laps).
    /// - Positive gap: AI is ahead -> slows down smoothly toward `minScale`.
    /// - Negative gap: AI is behind -> speeds up smoothly toward `maxScale`, faded to `1.0`
    ///   across the final-stretch fairness taper so AI never slingshots past on the finish straight.
    public func paceMultiplier(gapMeters: Double, raceProgress: Double) -> Double {
        switch policy {
        case .none:
            return 1.0

        case .uncapped:
            // Aggressive linear-plus-overshoot rubber-banding with no deadband and no final taper
            let scaled = -gapMeters / max(1.0, rampSpanMeters)
            let raw = 1.0 + scaled * 0.42
            return min(maxScale, max(minScale, raw))

        case .boundedFair:
            let absGap = abs(gapMeters)
            if absGap <= deadbandMeters {
                return 1.0
            }
            let t = (absGap - deadbandMeters) / max(1e-6, rampSpanMeters)
            let blend = Self.smoothstep(t)

            if gapMeters < 0 {
                // AI trailing: boost toward maxScale, subject to final-stretch fairness taper
                let boost = (maxScale - 1.0) * blend
                let taper: Double
                if raceProgress <= taperStartProgress {
                    taper = 1.0
                } else if raceProgress >= taperZeroProgress {
                    taper = 0.0
                } else {
                    let u = (raceProgress - taperStartProgress) / max(1e-6, taperZeroProgress - taperStartProgress)
                    taper = 1.0 - Self.smoothstep(u)
                }
                return 1.0 + boost * taper
            } else {
                // AI leading: ease off smoothly toward minScale
                let slowdown = (1.0 - minScale) * blend
                return 1.0 - slowdown
            }
        }
    }
}

// MARK: - Circuit & Multi-Lap Race Simulator

public struct CircuitSpec {
    public var lapLengthMeters: Double
    public var totalLaps: Int

    public var totalDistance: Double {
        lapLengthMeters * Double(totalLaps)
    }

    public init(lapLengthMeters: Double = 1000.0, totalLaps: Int = 3) {
        self.lapLengthMeters = lapLengthMeters
        self.totalLaps = totalLaps
    }

    /// Deterministic cornering speed factor in [0.84, 1.0] along normalized lap position s in [0, 1).
    /// Models 3 braking hairpins / chicanes per lap plus a fast finish straight on s in [0.82, 1.0).
    public func trackSpeedFactor(distanceMeters: Double) -> Double {
        let wrapped = distanceMeters.truncatingRemainder(dividingBy: lapLengthMeters)
        let s = (wrapped >= 0 ? wrapped : wrapped + lapLengthMeters) / lapLengthMeters
        // Three smooth corners at s = 0.22, 0.50, 0.72
        let d1 = (s - 0.22) / 0.055
        let d2 = (s - 0.50) / 0.065
        let d3 = (s - 0.72) / 0.050
        let c1 = exp(-(d1 * d1)) * 0.14
        let c2 = exp(-(d2 * d2)) * 0.16
        let c3 = exp(-(d3 * d3)) * 0.12
        return max(0.80, 1.0 - c1 - c2 - c3)
    }
}

public struct TelemetrySample: Equatable, Codable {
    public let time: Double
    public let raceProgress: Double
    public let playerDistance: Double
    public let aiDistance: Double
    public let gapMeters: Double        // aiDistance - playerDistance
    public let aiMultiplier: Double
}

public struct RaceResult: Equatable {
    public let policy: RubberBandPolicy
    public let playerWon: Bool
    public let finishTime: Double
    public let finalGapMeters: Double   // aiDistance - playerDistance at finish (negative = player ahead)
    public let meanAbsGapMeters: Double
    public let maxAbsGapMeters: Double
    public let maxMultiplierSeen: Double
    public let minMultiplierSeen: Double
    public let finalStretchMaxMult: Double
    public let samples: [TelemetrySample]
}

public struct RaceSimulator {
    /// Simulates a full multi-lap race with fixed timestep `dt` (default 1/60 s).
    /// Optional `playerMistakeAt` models a brief mid-race player off-track dip so trailing/catching
    /// dynamics are exercised cleanly.
    public static func simulate(
        circuit: CircuitSpec = CircuitSpec(),
        config: RubberBandConfig,
        playerBaseSpeed: Double,
        aiBaseSpeed: Double = 60.0,
        dt: Double = 1.0 / 60.0,
        seed: UInt64 = 42,
        sampleEverySteps: Int = 6,
        playerMistakeProgress: Double? = nil,
        playerInitialLeadMeters: Double = 0.0
    ) -> RaceResult {
        var rng = SplitMix64(seed: seed)
        let totalDist = circuit.totalDistance

        var playerDist = playerInitialLeadMeters
        var aiDist = 0.0
        var time = 0.0
        var step = 0

        var sumAbsGap = 0.0
        var maxAbsGap = 0.0
        var maxMult = 1.0
        var minMult = 1.0
        var finalStretchMaxMult = 1.0
        var samples: [TelemetrySample] = []

        let maxSteps = Int(180.0 / dt)
        while playerDist < totalDist && aiDist < totalDist && step < maxSteps {
            let leadDist = max(playerDist, aiDist)
            let progress = min(1.0, leadDist / totalDist)
            let gap = aiDist - playerDist

            let mult = config.paceMultiplier(gapMeters: gap, raceProgress: progress)
            if mult > maxMult { maxMult = mult }
            if mult < minMult { minMult = mult }
            if progress >= 0.95 && mult > finalStretchMaxMult {
                finalStretchMaxMult = mult
            }

            // Small deterministic pace variation (+/- 1.5%)
            let playerNoise = 1.0 + rng.nextSignedUnit() * 0.015
            let aiNoise = 1.0 + rng.nextSignedUnit() * 0.015

            var mistakePenalty = 1.0
            if let mp = playerMistakeProgress, abs(progress - mp) < 0.025 {
                mistakePenalty = 0.78
            }

            let pSpeed = playerBaseSpeed * circuit.trackSpeedFactor(distanceMeters: playerDist) * playerNoise * mistakePenalty
            let aSpeed = aiBaseSpeed * circuit.trackSpeedFactor(distanceMeters: aiDist) * aiNoise * mult

            if step % sampleEverySteps == 0 {
                samples.append(TelemetrySample(
                    time: time,
                    raceProgress: progress,
                    playerDistance: playerDist,
                    aiDistance: aiDist,
                    gapMeters: gap,
                    aiMultiplier: mult
                ))
            }

            playerDist += pSpeed * dt
            aiDist += aSpeed * dt
            time += dt
            step += 1

            let absG = abs(aiDist - playerDist)
            sumAbsGap += absG
            if absG > maxAbsGap { maxAbsGap = absG }
        }

        let finalGap = aiDist - playerDist
        let finalProgress = min(1.0, max(playerDist, aiDist) / totalDist)
        let finalMult = config.paceMultiplier(gapMeters: finalGap, raceProgress: finalProgress)
        samples.append(TelemetrySample(
            time: time,
            raceProgress: finalProgress,
            playerDistance: playerDist,
            aiDistance: aiDist,
            gapMeters: finalGap,
            aiMultiplier: finalMult
        ))

        return RaceResult(
            policy: config.policy,
            playerWon: playerDist >= aiDist,
            finishTime: time,
            finalGapMeters: finalGap,
            meanAbsGapMeters: sumAbsGap / Double(max(1, step)),
            maxAbsGapMeters: maxAbsGap,
            maxMultiplierSeen: maxMult,
            minMultiplierSeen: minMult,
            finalStretchMaxMult: finalStretchMaxMult,
            samples: samples
        )
    }
}
