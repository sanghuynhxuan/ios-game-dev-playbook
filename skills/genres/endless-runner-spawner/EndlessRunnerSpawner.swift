import Foundation

public struct SplitMix64 {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    public mutating func nextUnitDouble() -> Double {
        return Double(nextUInt64() >> 11) * (1.0 / Double(1 << 53))
    }

    public mutating func nextInt(upperBound: Int) -> Int {
        precondition(upperBound > 0)
        return Int(nextUInt64() % UInt64(upperBound))
    }
}

public enum CellKind: String, Equatable {
    case clear
    case barrier
    case coin
}

public enum ChunkDifficulty: String, CaseIterable, Equatable {
    case easy
    case medium
    case hard
}

public struct RunnerRow: Equatable {
    public let z: Double
    public let cells: [CellKind]  // always count == 3
    public let difficulty: ChunkDifficulty
    public let chunkId: Int

    public var safeLanes: [Int] {
        (0..<3).filter { cells[$0] != .barrier }
    }

    public var barrierCount: Int {
        cells.filter { $0 == .barrier }.count
    }
}

public struct ChunkTemplate {
    public let id: String
    public let difficulty: ChunkDifficulty
    /// Each inner array has 3 CellKind elements (lane 0, 1, 2).
    public let rows: [[CellKind]]

    public var rowCount: Int { rows.count }
}

public struct SpawnerConfig {
    public var baseSpeed: Double = 12.0       // m/s at 0m
    public var maxSpeed: Double = 28.0        // m/s cap
    public var rampDistance: Double = 800.0   // meters to reach maxSpeed
    public var rowSpacing: Double = 6.5       // meters between consecutive rows inside a chunk
    public var transitionGap: Double = 7.5    // meters between end of one chunk and start of next
    public var laneSwitchTime: Double = 0.20  // seconds needed per 1-lane shift

    public init() {}

    public func speed(at distance: Double) -> Double {
        let clamped = max(0.0, min(1.0, distance / max(1.0, rampDistance)))
        return min(maxSpeed, baseSpeed + (maxSpeed - baseSpeed) * clamped)
    }

    public func difficultyWeights(at distance: Double) -> (easy: Double, medium: Double, hard: Double) {
        let t = max(0.0, min(1.0, distance / 750.0))
        let easy = 0.72 * (1.0 - t) + 0.10 * t
        let medium = 0.24 * (1.0 - t) + 0.35 * t
        let hard = 0.04 * (1.0 - t) + 0.55 * t
        let sum = easy + medium + hard
        return (easy / sum, medium / sum, hard / sum)
    }
}

public struct TransitionValidator {
    /// Computes which lanes remain reachable after traversing `rows` starting from `startLanes`,
    /// given distance `entryGap` to row 0, `rowSpacing` between subsequent rows, current `speed`,
    /// and time cost `laneSwitchTime` per lane shift.
    public static func propagateReachableLanes(
        from startLanes: Set<Int>,
        through rows: [[CellKind]],
        entryGap: Double,
        rowSpacing: Double,
        speed: Double,
        laneSwitchTime: Double
    ) -> Set<Int> {
        var current = startLanes
        for (idx, row) in rows.enumerated() {
            let dist = (idx == 0) ? entryGap : rowSpacing
            let timeBudget = dist / max(0.1, speed)
            let maxShifts = Int(floor(timeBudget / max(1e-4, laneSwitchTime)))
            var next: Set<Int> = []
            for lane in 0..<3 where row[lane] != .barrier {
                for prev in current {
                    if abs(lane - prev) <= maxShifts {
                        next.insert(lane)
                        break
                    }
                }
            }
            if next.isEmpty {
                return []
            }
            current = next
        }
        return current
    }

    public static func isTransitionSolvable(
        exitLanes: Set<Int>,
        nextEntryRow: [CellKind],
        gapMeters: Double,
        speed: Double,
        laneSwitchTime: Double
    ) -> Bool {
        let reachable = propagateReachableLanes(
            from: exitLanes,
            through: [nextEntryRow],
            entryGap: gapMeters,
            rowSpacing: gapMeters,
            speed: speed,
            laneSwitchTime: laneSwitchTime
        )
        return !reachable.isEmpty
    }
}

public func defaultChunkLibrary() -> [ChunkTemplate] {
    let C = CellKind.clear
    let B = CellKind.barrier
    let O = CellKind.coin

    return [
        // EASY chunks (1 barrier per row max, generous open lanes, coins)
        ChunkTemplate(id: "easy_left_arc", difficulty: .easy, rows: [
            [B, O, C],
            [C, O, C],
            [C, C, B],
            [C, O, C],
        ]),
        ChunkTemplate(id: "easy_right_arc", difficulty: .easy, rows: [
            [C, O, B],
            [C, O, C],
            [B, C, C],
            [C, O, C],
        ]),
        ChunkTemplate(id: "easy_center_split", difficulty: .easy, rows: [
            [O, B, C],
            [O, C, C],
            [C, B, O],
            [C, C, O],
        ]),
        ChunkTemplate(id: "easy_coin_ribbon", difficulty: .easy, rows: [
            [C, O, C],
            [B, O, C],
            [C, O, B],
            [C, C, C],
        ]),

        // MEDIUM chunks (mix of 1 and 2 barriers, 1-lane slaloms)
        ChunkTemplate(id: "med_slalom_lr", difficulty: .medium, rows: [
            [O, B, B],
            [C, O, B],
            [B, O, C],
            [B, C, O],
        ]),
        ChunkTemplate(id: "med_slalom_rl", difficulty: .medium, rows: [
            [B, B, O],
            [B, O, C],
            [C, O, B],
            [O, C, B],
        ]),
        ChunkTemplate(id: "med_funnel_center", difficulty: .medium, rows: [
            [B, O, B],
            [C, O, C],
            [B, C, B],
            [O, C, C],
        ]),
        ChunkTemplate(id: "med_edge_squeeze", difficulty: .medium, rows: [
            [C, B, B],
            [O, C, B],
            [B, O, C],
            [B, B, O],
        ]),

        // HARD chunks (high barrier density, tight single-lane weaves, never 3 blocked)
        ChunkTemplate(id: "hard_tight_weave_a", difficulty: .hard, rows: [
            [O, B, B],
            [B, O, B],
            [B, B, O],
            [B, O, B],
        ]),
        ChunkTemplate(id: "hard_tight_weave_b", difficulty: .hard, rows: [
            [B, B, O],
            [B, O, B],
            [O, B, B],
            [B, O, B],
        ]),
        ChunkTemplate(id: "hard_center_needle", difficulty: .hard, rows: [
            [B, O, B],
            [B, C, B],
            [O, B, B],
            [B, O, B],
        ]),
        ChunkTemplate(id: "hard_double_step", difficulty: .hard, rows: [
            [B, O, B],
            [B, B, O],
            [B, O, B],
            [O, B, B],
        ]),
    ]
}

public struct EndlessRunnerSpawner {
    public let config: SpawnerConfig
    public let library: [ChunkTemplate]
    private var rng: SplitMix64
    public private(set) var cursorZ: Double = 16.0
    public private(set) var reachableLanes: Set<Int> = [0, 1, 2]
    public private(set) var spawnedChunks: Int = 0
    public private(set) var difficultyCounts: [ChunkDifficulty: Int] = [.easy: 0, .medium: 0, .hard: 0]

    public init(seed: UInt64, config: SpawnerConfig = SpawnerConfig(), library: [ChunkTemplate] = defaultChunkLibrary()) {
        self.rng = SplitMix64(seed: seed)
        self.config = config
        self.library = library
    }

    private mutating func sampleDifficulty(at distance: Double) -> ChunkDifficulty {
        let w = config.difficultyWeights(at: distance)
        let u = rng.nextUnitDouble()
        if u < w.easy { return .easy }
        if u < w.easy + w.medium { return .medium }
        return .hard
    }

    public mutating func spawnNextChunk() -> [RunnerRow] {
        let speed = config.speed(at: cursorZ)
        let targetDiff = sampleDifficulty(at: cursorZ)

        // Filter candidates matching target difficulty that preserve reachability
        var candidates: [(ChunkTemplate, Set<Int>)] = []
        for tpl in library where tpl.difficulty == targetDiff {
            let exitSet = TransitionValidator.propagateReachableLanes(
                from: reachableLanes,
                through: tpl.rows,
                entryGap: config.transitionGap,
                rowSpacing: config.rowSpacing,
                speed: speed,
                laneSwitchTime: config.laneSwitchTime
            )
            if !exitSet.isEmpty {
                candidates.append((tpl, exitSet))
            }
        }

        // Fallback: search entire library if target difficulty had no reachable transition
        if candidates.isEmpty {
            for tpl in library {
                let exitSet = TransitionValidator.propagateReachableLanes(
                    from: reachableLanes,
                    through: tpl.rows,
                    entryGap: config.transitionGap,
                    rowSpacing: config.rowSpacing,
                    speed: speed,
                    laneSwitchTime: config.laneSwitchTime
                )
                if !exitSet.isEmpty {
                    candidates.append((tpl, exitSet))
                }
            }
        }

        let chosenTpl: ChunkTemplate
        let nextReachable: Set<Int>
        if !candidates.isEmpty {
            let pick = candidates[rng.nextInt(upperBound: candidates.count)]
            chosenTpl = pick.0
            nextReachable = pick.1
        } else {
            // Guaranteed safe recovery row if custom library is restrictive
            chosenTpl = ChunkTemplate(id: "safe_recovery", difficulty: .easy, rows: [[.clear, .coin, .clear]])
            nextReachable = [0, 1, 2]
        }

        let cid = spawnedChunks
        spawnedChunks += 1
        difficultyCounts[chosenTpl.difficulty, default: 0] += 1

        var out: [RunnerRow] = []
        var z = cursorZ
        for (i, cells) in chosenTpl.rows.enumerated() {
            if i > 0 { z += config.rowSpacing }
            out.append(RunnerRow(z: z, cells: cells, difficulty: chosenTpl.difficulty, chunkId: cid))
        }
        cursorZ = z + config.transitionGap
        reachableLanes = nextReachable
        return out
    }

    public mutating func generateStream(upToDistance targetZ: Double) -> [RunnerRow] {
        var rows: [RunnerRow] = []
        while cursorZ <= targetZ {
            rows.append(contentsOf: spawnNextChunk())
        }
        return rows
    }
}

public struct RunnerRunResult {
    public let distance: Double
    public let alive: Bool
    public let coins: Int
    public let laneSwitches: Int
    public let trace: [(z: Double, lane: Double, speed: Double)]
}

public enum RunnerBotPolicy {
    case lookahead
    case recklessZeroSteer
}

public func simulateRunner(
    rows: [RunnerRow],
    config: SpawnerConfig,
    targetDistance: Double,
    policy: RunnerBotPolicy,
    recordTrace: Bool = false
) -> RunnerRunResult {
    let dt = 1.0 / 60.0
    var z = 0.0
    var currentLane = 1
    var visualLane = 1.0
    var switchTimer = 0.0
    var coins = 0
    var laneSwitches = 0
    var nextRowIdx = 0
    var trace: [(z: Double, lane: Double, speed: Double)] = []
    var sampleAcc = 0.0

    while z < targetDistance {
        let speed = config.speed(at: z)

        // Advance nextRowIdx to first row strictly ahead of current z
        while nextRowIdx < rows.count && rows[nextRowIdx].z <= z {
            nextRowIdx += 1
        }

        // Steering decision when not mid-switch
        if switchTimer > 0.0 {
            switchTimer = max(0.0, switchTimer - dt)
            // Smooth visual interpolation toward currentLane
            let diff = Double(currentLane) - visualLane
            let step = (dt / max(1e-4, config.laneSwitchTime))
            if abs(diff) <= step {
                visualLane = Double(currentLane)
            } else {
                visualLane += (diff > 0 ? step : -step)
            }
        } else {
            visualLane = Double(currentLane)
            if policy == .lookahead && nextRowIdx < rows.count {
                let row0 = rows[nextRowIdx]
                let row1 = (nextRowIdx + 1 < rows.count) ? rows[nextRowIdx + 1] : nil

                // Pick best safe lane in row0 that can also reach a safe lane in row1
                var bestLane = currentLane
                var bestScore = -1e9
                let maxShiftsToRow1: Int
                if let r1 = row1 {
                    let t1 = (r1.z - row0.z) / max(0.1, speed)
                    maxShiftsToRow1 = Int(floor(t1 / config.laneSwitchTime))
                } else {
                    maxShiftsToRow1 = 2
                }

                for cand in 0..<3 {
                    if row0.cells[cand] == .barrier { continue }
                    var canContinue = true
                    if let r1 = row1 {
                        canContinue = (0..<3).contains { l1 in
                            r1.cells[l1] != .barrier && abs(l1 - cand) <= maxShiftsToRow1
                        }
                    }
                    if !canContinue { continue }
                    // Prefer minimal lane shifts, slight bonus for coins
                    var score = -Double(abs(cand - currentLane)) * 10.0
                    if row0.cells[cand] == .coin { score += 2.5 }
                    if score > bestScore {
                        bestScore = score
                        bestLane = cand
                    }
                }

                if bestLane != currentLane {
                    currentLane += (bestLane > currentLane ? 1 : -1)
                    switchTimer = config.laneSwitchTime
                    laneSwitches += 1
                }
            }
        }

        let prevZ = z
        z += speed * dt

        // Check row crossings in (prevZ, z]
        var idx = nextRowIdx
        while idx < rows.count && rows[idx].z <= z {
            let row = rows[idx]
            if row.z > prevZ {
                // Player collides if target lane (or visual lane mid-switch) hits a barrier
                let occupiedLane = Int(round(visualLane))
                let cell = row.cells[max(0, min(2, occupiedLane))]
                if cell == .barrier {
                    if recordTrace {
                        trace.append((z: row.z, lane: visualLane, speed: speed))
                    }
                    return RunnerRunResult(distance: row.z, alive: false, coins: coins, laneSwitches: laneSwitches, trace: trace)
                } else if cell == .coin {
                    coins += 1
                }
            }
            idx += 1
        }

        if recordTrace {
            sampleAcc += speed * dt
            if sampleAcc >= 1.2 || trace.isEmpty {
                trace.append((z: z, lane: visualLane, speed: speed))
                sampleAcc = 0.0
            }
        }
    }

    return RunnerRunResult(distance: targetDistance, alive: true, coins: coins, laneSwitches: laneSwitches, trace: trace)
}
