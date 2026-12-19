import Foundation

var passedChecks = 0

func check(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
    passedChecks += 1
}

func dumpScenarioJSON() {
    var board = TacticsBoard.makeDemoBoard()
    // Place units in an active mid-skirmish snapshot so B1 has reachable cover tiles and valid shots.
    board.units = [
        TacticsUnit(id: 1, name: "B1", team: .blue, pos: GridPos(1, 5), hp: 100, movePoints: 4, attackRange: 5, attackDamage: 40, baseHitChance: 0.85),
        TacticsUnit(id: 2, name: "B2", team: .blue, pos: GridPos(2, 6), hp: 80,  movePoints: 4, attackRange: 5, attackDamage: 35, baseHitChance: 0.85),
        TacticsUnit(id: 3, name: "R1", team: .red,  pos: GridPos(6, 3), hp: 70,  movePoints: 4, attackRange: 5, attackDamage: 38, baseHitChance: 0.85),
        TacticsUnit(id: 4, name: "R2", team: .red,  pos: GridPos(7, 5), hp: 35,  movePoints: 4, attackRange: 5, attackDamage: 35, baseHitChance: 0.85),
    ]

    let actor = board.units[0]
    let reachable = board.reachableTiles(for: actor)
    let evals = board.evaluateTiles(for: actor)
    let best = evals[0]

    struct DumpTileScore: Codable {
        let x: Int
        let y: Int
        let moveCost: Int
        let score: Double
        let coverScore: Double
        let offenseScore: Double
        let threatPenalty: Double
        let coverDirLevel: Int
    }
    struct DumpUnit: Codable {
        let id: Int
        let name: String
        let team: String
        let x: Int
        let y: Int
        let hp: Int
        let maxHP: Int
    }
    struct DumpShot: Codable {
        let fromX: Int
        let fromY: Int
        let toX: Int
        let toY: Int
        let targetName: String
        let hitChance: Double
        let coverLevel: Int
        let flanked: Bool
        let lethal: Bool
        let line: [[Int]]
    }
    struct DumpPayload: Codable {
        let width: Int
        let height: Int
        let tiles: [Int]
        let units: [DumpUnit]
        let actorID: Int
        let chosenX: Int
        let chosenY: Int
        let chosenScore: Double
        let evals: [DumpTileScore]
        let shot: DumpShot?
    }

    let enemies = board.units.filter { $0.isAlive && $0.team != actor.team }
    let dumpEvals: [DumpTileScore] = evals.map { ev in
        var bestCov = 0
        for e in enemies {
            let c = board.directionalCover(attackerPos: e.pos, defenderPos: ev.tile).rawValue
            if c > bestCov { bestCov = c }
        }
        return DumpTileScore(
            x: ev.tile.x,
            y: ev.tile.y,
            moveCost: reachable[ev.tile] ?? 0,
            score: ev.score,
            coverScore: ev.coverScore,
            offenseScore: ev.offenseScore,
            threatPenalty: ev.threatPenalty,
            coverDirLevel: bestCov
        )
    }

    var shot: DumpShot? = nil
    if let tid = best.targetID, let target = board.unit(withID: tid) {
        let prev = board.previewAttack(attacker: actor, from: best.tile, target: target)
        let line = board.bresenhamLine(from: best.tile, to: target.pos).map { [$0.x, $0.y] }
        shot = DumpShot(
            fromX: best.tile.x,
            fromY: best.tile.y,
            toX: target.pos.x,
            toY: target.pos.y,
            targetName: target.name,
            hitChance: prev.hitChance,
            coverLevel: prev.cover.rawValue,
            flanked: prev.isFlanked,
            lethal: prev.isLethal,
            line: line
        )
    }

    let payload = DumpPayload(
        width: board.width,
        height: board.height,
        tiles: board.tiles.map { $0.rawValue },
        units: board.units.map {
            DumpUnit(id: $0.id, name: $0.name, team: $0.team.name, x: $0.pos.x, y: $0.pos.y, hp: $0.hp, maxHP: $0.maxHP)
        },
        actorID: actor.id,
        chosenX: best.tile.x,
        chosenY: best.tile.y,
        chosenScore: best.score,
        evals: dumpEvals,
        shot: shot
    )

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(payload), let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

func runStats() {
    var blueWins = 0
    var redWins = 0
    var totalTurns = 0
    var totalShots = 0
    var totalHits = 0
    var totalFlanks = 0
    let trials = 100

    let t0 = Date()
    for s in 1...trials {
        var b = TacticsBoard.makeDemoBoard()
        let res = b.runSkirmish(seed: UInt64(s * 7919))
        if res.winner == .blue { blueWins += 1 }
        if res.winner == .red { redWins += 1 }
        totalTurns += res.turnsElapsed
        for a in res.actions where a.targetID != nil {
            totalShots += 1
            if a.hit { totalHits += 1 }
            if a.flanked { totalFlanks += 1 }
        }
    }
    let elapsedMs = Date().timeIntervalSince(t0) * 1000.0
    print(String(format: "STATS trials=%d blueWins=%d redWins=%d avgTurns=%.2f shots=%d hitRate=%.1f%% flankedShots=%d totalMs=%.2f",
                 trials, blueWins, redWins, Double(totalTurns) / Double(trials), totalShots,
                 Double(totalHits) * 100.0 / Double(max(1, totalShots)), totalFlanks, elapsedMs))

    // Benchmark AI tile evaluations on 10x8 map
    let benchBoard = TacticsBoard.makeDemoBoard()
    let unit = benchBoard.units[0]
    let iters = 2000
    let b0 = Date()
    var checksum = 0.0
    for _ in 0..<iters {
        let evs = benchBoard.evaluateTiles(for: unit)
        checksum += evs[0].score
    }
    let benchUs = Date().timeIntervalSince(b0) * 1_000_000.0 / Double(iters)
    print(String(format: "BENCH aiEvalUs=%.2f checksum=%.1f", benchUs, checksum))
}

if CommandLine.arguments.contains("--dump") {
    dumpScenarioJSON()
    exit(0)
}

if CommandLine.arguments.contains("--stats") {
    runStats()
    exit(0)
}

// MARK: - Verification Checks

// 1. Weighted BFS movement range respects MP, forest cost (2), and walls (blocked)
do {
    var board = TacticsBoard(width: 7, height: 5)
    board.setTile(GridPos(2, 2), .forest)
    board.setTile(GridPos(3, 2), .forest)
    board.setTile(GridPos(1, 1), .fullWall)
    let u = TacticsUnit(id: 1, name: "B1", team: .blue, pos: GridPos(1, 2), movePoints: 3)
    board.units = [u]

    let reach = board.reachableTiles(for: u)
    let ok = reach[GridPos(1, 2)] == 0
        && reach[GridPos(2, 2)] == 2
        && reach[GridPos(3, 2)] == nil
        && reach[GridPos(1, 1)] == nil
        && reach[GridPos(0, 2)] == 1
        && reach[GridPos(1, 4)] == 2
    check(ok, "weighted BFS must respect plain=1, forest=2, walls=blocked, and MP=3")
}

// 2. Bresenham line-of-sight: high wall blocks LOS, low wall and forest do not
do {
    var board = TacticsBoard(width: 7, height: 5)
    board.setTile(GridPos(3, 2), .fullWall)
    board.setTile(GridPos(3, 3), .halfWall)
    board.setTile(GridPos(3, 1), .forest)
    let ok = !board.hasLineOfSight(from: GridPos(1, 2), to: GridPos(5, 2))
        && board.hasLineOfSight(from: GridPos(1, 3), to: GridPos(5, 3))
        && board.hasLineOfSight(from: GridPos(1, 1), to: GridPos(5, 1))
    check(ok, "fullWall must block Bresenham LOS while halfWall and forest stay transparent")
}

// 3. Directional half cover reduces hit chance by 25%
do {
    var board = TacticsBoard(width: 8, height: 5)
    board.setTile(GridPos(4, 2), .halfWall)
    let atk = TacticsUnit(id: 1, name: "B1", team: .blue, pos: GridPos(1, 2), attackRange: 6, baseHitChance: 0.85)
    let def = TacticsUnit(id: 2, name: "R1", team: .red,  pos: GridPos(5, 2))
    board.units = [atk, def]

    let halfPrev = board.previewAttack(attacker: atk, from: atk.pos, target: def)
    check(halfPrev.cover == .half && !halfPrev.isFlanked && abs(halfPrev.hitChance - 0.60) < 1e-6,
          "adjacent half wall facing attacker should apply -25% cover penalty (0.60)")
}

// 4. Directional full cover reduces hit chance by 50%
do {
    var board = TacticsBoard(width: 8, height: 5)
    board.setTile(GridPos(5, 1), .fullWall)
    let atk = TacticsUnit(id: 1, name: "B1", team: .blue, pos: GridPos(2, 0), attackRange: 6, baseHitChance: 0.85)
    let def = TacticsUnit(id: 2, name: "R1", team: .red,  pos: GridPos(5, 2))
    board.units = [atk, def]
    let fullPrev = board.previewAttack(attacker: atk, from: atk.pos, target: def)
    check(fullPrev.canAttack && fullPrev.cover == .full && abs(fullPrev.hitChance - 0.35) < 1e-6,
          "full cover wall on attacker side should apply -50% penalty (0.35)")
}

// 5. Flanking from the exposed opposite side negates cover
do {
    var board = TacticsBoard(width: 8, height: 5)
    board.setTile(GridPos(4, 2), .fullWall) // Cover on West side of defender (5,2)
    let flanker = TacticsUnit(id: 1, name: "B1", team: .blue, pos: GridPos(7, 2), attackRange: 5, baseHitChance: 0.85)
    let def = TacticsUnit(id: 2, name: "R1", team: .red, pos: GridPos(5, 2))
    board.units = [flanker, def]

    let prev = board.previewAttack(attacker: flanker, from: flanker.pos, target: def)
    check(prev.canAttack && prev.cover == .none && prev.isFlanked && abs(prev.hitChance - 0.85) < 1e-6,
          "attacking from exposed east side must flank and negate west cover")
}

// 6. Out-of-range attack is rejected
do {
    let board = TacticsBoard(width: 10, height: 5)
    let atk = TacticsUnit(id: 1, name: "B1", team: .blue, pos: GridPos(0, 2), attackRange: 4)
    let def = TacticsUnit(id: 2, name: "R1", team: .red,  pos: GridPos(6, 2))
    let prev = board.previewAttack(attacker: atk, from: atk.pos, target: def)
    check(!prev.inRange && !prev.canAttack && prev.hitChance == 0.0, "out-of-range shot must be rejected")
}

// 7. Tactical AI prefers covered firing tile over exposed firing tile with equal offense
do {
    var board = TacticsBoard(width: 8, height: 5)
    board.setTile(GridPos(3, 2), .halfWall)
    let blue = TacticsUnit(id: 1, name: "B1", team: .blue, pos: GridPos(1, 2), movePoints: 2, attackRange: 5, attackDamage: 30)
    let red = TacticsUnit(id: 2, name: "R1", team: .red,  pos: GridPos(6, 2), hp: 100, movePoints: 3, attackRange: 5, attackDamage: 30)
    board.units = [blue, red]

    let evals = board.evaluateTiles(for: blue)
    let best = evals[0]
    let coveredEval = evals.first { $0.tile == GridPos(2, 2) }!
    let exposedEval = evals.first { $0.tile == GridPos(2, 1) }!
    check(best.tile == GridPos(2, 2) && coveredEval.score > exposedEval.score && coveredEval.threatPenalty < exposedEval.threatPenalty,
          "AI must choose covered firing tile (2,2) over exposed tile (2,1)")
}

// 8. Tactical AI prioritizes a lethal kill shot over a non-lethal poke
do {
    var board = TacticsBoard(width: 9, height: 5)
    let blue = TacticsUnit(id: 1, name: "B1", team: .blue, pos: GridPos(2, 2), movePoints: 1, attackRange: 5, attackDamage: 40, baseHitChance: 0.85)
    let fullHP = TacticsUnit(id: 2, name: "R1", team: .red, pos: GridPos(6, 2), hp: 100, attackRange: 5, attackDamage: 35)
    let lowHP  = TacticsUnit(id: 3, name: "R2", team: .red, pos: GridPos(5, 3), hp: 30,  attackRange: 5, attackDamage: 35)
    board.units = [blue, fullHP, lowHP]

    let evals = board.evaluateTiles(for: blue)
    check(evals[0].targetID == lowHP.id, "AI must prioritize lethal kill target R2 over full-HP target R1")
}

// 9. Tactical AI scores flanking position higher than shooting into full cover (equal exposure)
do {
    var board = TacticsBoard(width: 9, height: 7)
    board.setTile(GridPos(4, 3), .fullWall)
    let blue = TacticsUnit(id: 1, name: "B1", team: .blue, pos: GridPos(3, 0), movePoints: 2, attackRange: 4, attackDamage: 35, baseHitChance: 0.85)
    let red = TacticsUnit(id: 2, name: "R1", team: .red,  pos: GridPos(5, 3), hp: 100, attackRange: 4, attackDamage: 35)
    board.units = [blue, red]

    let evals = board.evaluateTiles(for: blue)
    let best = evals[0]
    let preview = board.previewAttack(attacker: blue, from: best.tile, target: red)
    check(preview.isFlanked && preview.cover == .none, "AI should move to flank enemy instead of shooting into cover, got \(best.tile)")
}

// 10. Deterministic 2v2 skirmish terminates with a winner and valid final HP
do {
    var b = TacticsBoard.makeDemoBoard()
    let res = b.runSkirmish(seed: 42, maxTurns: 40)
    let ok: Bool = {
        guard let winner = res.winner, res.turnsElapsed > 0, res.turnsElapsed <= 40 else { return false }
        let loserTeam: Team = (winner == .blue) ? .red : .blue
        let losersAlive = res.finalUnits.filter { $0.team == loserTeam && $0.isAlive }
        let winnersAlive = res.finalUnits.filter { $0.team == winner && $0.isAlive }
        return losersAlive.isEmpty && !winnersAlive.isEmpty
    }()
    check(ok, "2v2 skirmish must terminate with a clear winner and 0 living losers")
}

// 11. Determinism: identical seed produces identical action log and final state
do {
    var b1 = TacticsBoard.makeDemoBoard()
    var b2 = TacticsBoard.makeDemoBoard()
    let r1 = b1.runSkirmish(seed: 1337)
    let r2 = b2.runSkirmish(seed: 1337)
    check(r1 == r2, "identical seeds must produce identical skirmish results")
}

// 12. Batch of 20 distinct seeds all resolve cleanly and allow both teams to win
do {
    var winners: Set<Int> = []
    var allResolved = true
    for s in 1...20 {
        var b = TacticsBoard.makeDemoBoard()
        let res = b.runSkirmish(seed: UInt64(s * 1013))
        if let w = res.winner {
            winners.insert(w.rawValue)
        } else {
            allResolved = false
        }
    }
    check(allResolved && winners.count == 2, "20 seeded skirmishes should all resolve and allow both teams to win")
}

// 13. Performance sanity: evaluating all reachable tiles stays well under 2 ms
do {
    let b = TacticsBoard.makeDemoBoard()
    let u = b.units[0]
    let t0 = Date()
    for _ in 0..<200 {
        _ = b.evaluateTiles(for: u)
    }
    let avgMs = Date().timeIntervalSince(t0) * 1000.0 / 200.0
    check(avgMs < 2.0, "AI tile evaluation should average well under 2ms, got \(avgMs)ms")
}

print("turn-based-tactics-grid: \(passedChecks) checks, all checks PASS")
