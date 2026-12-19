import Foundation

var passedChecks = 0

func check(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
    passedChecks += 1
}

func dumpPuzzleJSON() {
    let (board, sol) = SokobanBoard.generate(
        width: 8,
        height: 7,
        boxCount: 3,
        reverseSteps: 48,
        minSolutionMoves: 12,
        seed: 2026
    )
    let dead = board.computeStaticDeadSquares().sorted()

    // Replay solution to capture player trajectory and push waypoints
    var sim = board
    var playerPath: [[Int]] = [[sim.player.x, sim.player.y]]
    var pushSteps: [[Int]] = [] // [stepIdx, fromX, fromY, toX, toY]
    for (idx, dir) in sol.moves.enumerated() {
        let nextP = sim.player.moved(dir)
        let isPush = sim.hasBox(at: nextP)
        let beyond = nextP.moved(dir)
        _ = sim.step(dir)
        playerPath.append([sim.player.x, sim.player.y])
        if isPush {
            pushSteps.append([idx + 1, nextP.x, nextP.y, beyond.x, beyond.y])
        }
    }

    struct DumpPayload: Codable {
        let width: Int
        let height: Int
        let walls: [Bool]
        let goals: [[Int]]
        let initialBoxes: [[Int]]
        let initialPlayer: [Int]
        let deadSquares: [[Int]]
        let solvedBoxes: [[Int]]
        let solvedPlayer: [Int]
        let moves: [String]
        let pushes: Int
        let statesExpanded: Int
        let playerPath: [[Int]]
        let pushSteps: [[Int]]
    }

    let payload = DumpPayload(
        width: board.width,
        height: board.height,
        walls: board.walls,
        goals: board.goals.sorted().map { [$0.x, $0.y] },
        initialBoxes: board.boxes.map { [$0.x, $0.y] },
        initialPlayer: [board.player.x, board.player.y],
        deadSquares: dead.map { [$0.x, $0.y] },
        solvedBoxes: sim.boxes.map { [$0.x, $0.y] },
        solvedPlayer: [sim.player.x, sim.player.y],
        moves: sol.moves.map { $0.symbol },
        pushes: sol.pushes,
        statesExpanded: sol.statesExpanded,
        playerPath: playerPath,
        pushSteps: pushSteps
    )

    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? enc.encode(payload), let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

func runStats() {
    let trials = 20
    var sumMoves = 0
    var sumPushes = 0
    var sumAStarExp = 0
    var sumBFSExp = 0
    var sumDead = 0

    let t0 = Date()
    for i in 1...trials {
        let (board, astarSol) = SokobanBoard.generate(
            width: 8,
            height: 7,
            boxCount: 2,
            reverseSteps: 40,
            minSolutionMoves: 10,
            seed: UInt64(i * 4099)
        )
        let bfsSol = board.solveBFS(maxExpanded: 100_000)!
        sumMoves += astarSol.moves.count
        sumPushes += astarSol.pushes
        sumAStarExp += astarSol.statesExpanded
        sumBFSExp += bfsSol.statesExpanded
        sumDead += board.computeStaticDeadSquares().count
    }
    let totalMs = Date().timeIntervalSince(t0) * 1000.0
    print(String(format: "STATS trials=%d avgMoves=%.2f avgPushes=%.2f avgAStarExp=%.1f avgBFSExp=%.1f speedup=%.2fx avgDeadSquares=%.1f totalMs=%.2f",
                 trials,
                 Double(sumMoves) / Double(trials),
                 Double(sumPushes) / Double(trials),
                 Double(sumAStarExp) / Double(trials),
                 Double(sumBFSExp) / Double(trials),
                 Double(sumBFSExp) / Double(max(1, sumAStarExp)),
                 Double(sumDead) / Double(trials),
                 totalMs))
}

if CommandLine.arguments.contains("--dump") {
    dumpPuzzleJSON()
    exit(0)
}

if CommandLine.arguments.contains("--stats") {
    runStats()
    exit(0)
}

// MARK: - Verification Checks

// 1. Valid box push moves box onto goal and updates counters
do {
    var b = SokobanBoard.parse([
        "######",
        "#@$. #",
        "######",
    ])
    let moved = b.step(.right)
    check(moved && b.isSolved && b.player == Cell(2, 1) && b.boxes == [Cell(3, 1)] && b.moveCount == 1 && b.pushCount == 1,
          "valid push should move box onto goal and solve the board")
}

// 2. Double-box push is rejected and leaves state unchanged
do {
    var b = SokobanBoard.parse([
        "#######",
        "#@$$. #",
        "#######",
    ])
    let before = b
    let moved = b.step(.right)
    check(!moved && b == before, "double-box push must be rejected without mutating board")
}

// 3. Wall push and wall walk are rejected
do {
    var b = SokobanBoard.parse([
        "#####",
        "#@$##",
        "# . #",
        "#####",
    ])
    let before = b
    let pushIntoWall = b.step(.right)
    let walkIntoWall = b.step(.left)
    check(!pushIntoWall && !walkIntoWall && b == before, "wall push and wall walk must be rejected")
}

// 4. Undo stack restores exact prior state across walks and pushes
do {
    var b = SokobanBoard.parse([
        "#######",
        "# @$. #",
        "#     #",
        "#######",
    ])
    let snap0 = b
    _ = b.step(.left)
    let snap1 = b
    _ = b.step(.right)
    _ = b.step(.right) // pushes box onto goal
    let solvedAfterPush = b.isSolved
    let u1 = b.undo()
    let u2 = b.undo()
    let matchesSnap1 = (b == snap1)
    let u3 = b.undo()
    let matchesSnap0 = (b == snap0)
    let extraUndo = b.undo()
    check(solvedAfterPush && u1 && u2 && matchesSnap1 && u3 && matchesSnap0 && !extraUndo,
          "undo stack must restore every walk and push cleanly down to empty stack")
}

// 5. Corner dead-square detector flags non-goal corners and spares goal corners
do {
    let b = SokobanBoard.parse([
        "######",
        "#.   #",
        "#    #",
        "#  @ #",
        "######",
    ])
    let dead = b.computeStaticDeadSquares()
    let ok = !b.isCornerDeadSquare(Cell(1, 1))  // top-left is a goal corner -> NOT dead
        && !dead.contains(Cell(1, 1))
        && b.isCornerDeadSquare(Cell(4, 1))     // top-right non-goal corner -> dead
        && dead.contains(Cell(4, 1))
        && b.isCornerDeadSquare(Cell(1, 3))     // bottom-left non-goal corner -> dead
        && dead.contains(Cell(1, 3))
        && b.isCornerDeadSquare(Cell(4, 3))     // bottom-right non-goal corner -> dead
        && dead.contains(Cell(4, 3))
    check(ok, "corner dead-square detector must flag non-goal corners and spare goal corners")
}

// 6. Wall-segment dead-square detector flags goal-free wall row and spares row with a goal
do {
    let b = SokobanBoard.parse([
        "#######",
        "#     #",
        "#  @  #",
        "#  .  #",
        "#######",
    ])
    let dead = b.computeStaticDeadSquares()
    // Top wall row y=1 has no goals anywhere along it -> every tile on y=1 is statically dead
    let topRowDead = (1...5).allSatisfy { dead.contains(Cell($0, 1)) }
    // Bottom wall row y=3 contains goal at (3,3) -> (2,3) and (4,3) can still be pushed onto (3,3)
    let bottomNearGoalAlive = !dead.contains(Cell(2, 3)) && !dead.contains(Cell(3, 3)) && !dead.contains(Cell(4, 3))
    check(topRowDead && bottomNearGoalAlive, "static detector must flag goal-free wall segments and spare goal segments")
}

// 7. BFS and A* find identical optimal move count on a hand-crafted 2-box puzzle, with A* expanding fewer states
do {
    let puzzle = SokobanBoard.parse([
        "########",
        "#  .   #",
        "#  $ # #",
        "# @$.  #",
        "#      #",
        "########",
    ])
    let bfs = puzzle.solveBFS()
    let astar = puzzle.solveAStar()
    let ok: Bool = {
        guard let bSol = bfs, let aSol = astar else { return false }
        return bSol.moves.count == aSol.moves.count
            && aSol.moves.count > 0
            && aSol.statesExpanded <= bSol.statesExpanded
    }()
    check(ok, "BFS and A* must find identical optimal length with A* expanding <= BFS states")
}

// 8. Unsolvable board (box trapped in non-goal corner) returns nil cleanly
do {
    let trapped = SokobanBoard.parse([
        "######",
        "#$   #",
        "#  @ #",
        "#   .#",
        "######",
    ])
    let solBFS = trapped.solveBFS()
    let solAStar = trapped.solveAStar()
    check(solBFS == nil && solAStar == nil, "box trapped in non-goal corner must be detected as unsolvable (nil)")
}

// 9. Reverse-pull generator produces 5 distinct seeded puzzles that are unsolved initially and pass forward solver
do {
    var fingerprints: Set<String> = []
    var allValid = true
    for i in 1...5 {
        let (board, sol) = SokobanBoard.generate(
            width: 8,
            height: 7,
            boxCount: 2,
            reverseSteps: 40,
            minSolutionMoves: 10,
            seed: UInt64(900 + i * 73)
        )
        fingerprints.insert(board.fingerprint())
        if board.isSolved || sol.moves.count < 10 {
            allValid = false
        }
    }
    check(allValid && fingerprints.count == 5, "reverse-pull generator must create 5 distinct unsolved solvable puzzles")
}

// 10. Replaying solver moves solves every generated puzzle 100%
do {
    var allReplayedOK = true
    for i in 1...5 {
        var (board, sol) = SokobanBoard.generate(
            width: 8,
            height: 7,
            boxCount: 2,
            reverseSteps: 40,
            minSolutionMoves: 10,
            seed: UInt64(900 + i * 73)
        )
        for dir in sol.moves {
            if !board.step(dir) {
                allReplayedOK = false
                break
            }
        }
        if !board.isSolved || board.pushCount != sol.pushes {
            allReplayedOK = false
        }
    }
    check(allReplayedOK, "replaying solver moves must legally solve 100% of generated boards with matching push count")
}

// 11. Determinism: identical seed produces identical generated board and identical solution
do {
    let a = SokobanBoard.generate(width: 8, height: 7, boxCount: 3, reverseSteps: 44, minSolutionMoves: 10, seed: 2026)
    let b = SokobanBoard.generate(width: 8, height: 7, boxCount: 3, reverseSteps: 44, minSolutionMoves: 10, seed: 2026)
    check(a.board == b.board && a.solution == b.solution, "same seed must generate identical puzzle and solution")
}

// 12. Performance sanity: generating and solving a 3-box puzzle completes quickly
do {
    let t0 = Date()
    let (board, sol) = SokobanBoard.generate(width: 8, height: 7, boxCount: 3, reverseSteps: 48, minSolutionMoves: 12, seed: 2026)
    let elapsedMs = Date().timeIntervalSince(t0) * 1000.0
    check(!board.isSolved && sol.moves.count >= 12 && elapsedMs < 250.0,
          "3-box generate+solve should finish cleanly under 250ms, got \(elapsedMs)ms")
}

print("puzzle-sliding-and-sokoban: \(passedChecks) checks, all checks PASS")
