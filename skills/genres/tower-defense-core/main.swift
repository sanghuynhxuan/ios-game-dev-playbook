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
    var game = TowerDefenseGame.makeShowcaseMap()
    let initialPath = game.currentPath
    let bot = GreedyDefenseBot()
    let waves = makeDefaultWaves(count: 8)
    var reports: [[String: Any]] = []

    for w in waves {
        bot.spendGold(on: &game)
        let rep = game.runWave(w)
        reports.append([
            "wave": rep.waveNumber,
            "totalWaveHp": rep.totalWaveHp,
            "totalTowerDps": rep.totalTowerDps,
            "lives": rep.livesRemaining,
            "gold": rep.goldAfter,
            "towers": rep.towerCount,
            "pathLength": rep.pathLength,
        ])
    }

    let payload: [String: Any] = [
        "width": game.width,
        "height": game.height,
        "spawn": [game.spawn.x, game.spawn.y],
        "exit": [game.exit.x, game.exit.y],
        "walls": game.walls.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.map { [$0.x, $0.y] },
        "initialPath": initialPath.map { [$0.x, $0.y] },
        "finalPath": game.currentPath.map { [$0.x, $0.y] },
        "towers": game.towers.map { t in
            [
                "x": t.pos.x,
                "y": t.pos.y,
                "level": t.level,
                "range": t.stats.range,
                "policy": t.policy.rawValue,
                "dps": t.stats.dps,
            ] as [String: Any]
        },
        "waves": reports,
        "totalKills": game.totalKills,
        "totalLeaks": game.totalLeaks,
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

// 1. Tower placement on a valid cell on the current path updates the BFS path dynamically
do {
    var g = TowerDefenseGame(width: 9, height: 5, spawn: GridPos(0, 2), exit: GridPos(8, 2))
    let beforeLen = g.currentPath.count
    let placed = g.placeTower(at: GridPos(4, 2))
    let afterPath = g.currentPath
    check(placed && !afterPath.contains(GridPos(4, 2)) && afterPath.count > beforeLen,
          "Placing tower on path must reroute BFS around it (before=\(beforeLen), after=\(afterPath.count))")
}

// 2. Placement that seals off all routes from spawn to exit is strictly rejected
do {
    // 5x3 corridor with walls at (2, 0) and (2, 2); only (2, 1) connects spawn to exit
    let walls: Set<GridPos> = [GridPos(2, 0), GridPos(2, 2)]
    var g = TowerDefenseGame(width: 5, height: 3, spawn: GridPos(0, 1), exit: GridPos(4, 1), walls: walls)
    let beforeGold = g.gold
    let canSeal = g.canPlaceTower(at: GridPos(2, 1))
    let placed = g.placeTower(at: GridPos(2, 1))
    check(!canSeal && !placed && g.gold == beforeGold && g.towers.isEmpty,
          "Placement sealing all spawn-to-exit routes must be rejected without spending gold")
}

// 3, 4, 5, 6. Targeting policies: .first, .last, .strongest, .closest
do {
    var g = TowerDefenseGame(width: 10, height: 5, spawn: GridPos(0, 2), exit: GridPos(9, 2))
    g.gold = 500
    // Tower at (4, 1) -> center (4.5, 1.5), level 2 range = 3.0
    _ = g.placeTower(at: GridPos(4, 1), policy: .first)
    _ = g.upgradeTower(id: 1)

    let path = g.currentPath
    // Construct 3 enemies all within range 3.0 of (4.5, 1.5):
    // E1 (id 10): x=6.2, y=2.5 (closest to exit -> .first), hp=40, dist^2 = 1.7^2 + 1^2 = 3.89
    // E2 (id 20): x=4.5, y=2.5 (directly above tower -> .closest), hp=120 (.strongest), dist^2 = 1.0
    // E3 (id 30): x=2.8, y=2.5 (farthest from exit -> .last), hp=60, dist^2 = 1.7^2 + 1^2 = 3.89
    g.enemies = [
        EnemyUnit(id: 10, x: 6.2, y: 2.5, hp: 40, maxHp: 40, speed: 1.0, bounty: 10, path: path, pathIndex: 7),
        EnemyUnit(id: 20, x: 4.5, y: 2.5, hp: 120, maxHp: 120, speed: 1.0, bounty: 10, path: path, pathIndex: 5),
        EnemyUnit(id: 30, x: 2.8, y: 2.5, hp: 60, maxHp: 60, speed: 1.0, bounty: 10, path: path, pathIndex: 3),
    ]

    var t = g.towers[0]
    t.policy = .first
    let pickFirst = g.selectTarget(for: t)?.id
    check(pickFirst == 10, ".first must target enemy closest to exit (got \(String(describing: pickFirst)))")

    t.policy = .last
    let pickLast = g.selectTarget(for: t)?.id
    check(pickLast == 30, ".last must target enemy farthest from exit (got \(String(describing: pickLast)))")

    t.policy = .strongest
    let pickStrong = g.selectTarget(for: t)?.id
    check(pickStrong == 20, ".strongest must target highest-HP enemy (got \(String(describing: pickStrong)))")

    t.policy = .closest
    let pickClosest = g.selectTarget(for: t)?.id
    check(pickClosest == 20, ".closest must target nearest Euclidean enemy (got \(String(describing: pickClosest)))")
}

// 7. Upgrade curve deducts exact gold, raises DPS and range, and improves DPS-per-gold efficiency
do {
    var g = TowerDefenseGame(width: 8, height: 5, spawn: GridPos(0, 2), exit: GridPos(7, 2))
    g.gold = 200
    _ = g.placeTower(at: GridPos(3, 1))
    let dps1 = g.towers[0].stats.dps
    let eff1 = dps1 / Double(g.towers[0].totalInvestedGold)

    let up2 = g.upgradeTower(id: 1)
    let dps2 = g.towers[0].stats.dps
    let eff2 = dps2 / Double(g.towers[0].totalInvestedGold)

    let up3 = g.upgradeTower(id: 1)
    let dps3 = g.towers[0].stats.dps
    let eff3 = dps3 / Double(g.towers[0].totalInvestedGold)

    let up4 = g.upgradeTower(id: 1) // beyond max level 3 must fail
    check(up2 && up3 && !up4 && g.gold == (200 - 50 - 45 - 70) &&
          dps1 < dps2 && dps2 < dps3 && eff1 < eff2 && eff2 < eff3,
          "Upgrades must deduct exact gold, scale DPS, and increase efficiency (gold=\(g.gold), dps=\(dps1)/\(dps2)/\(dps3))")
}

// 8. Enemy reaching exit subtracts lives and increments leaks
do {
    var g = TowerDefenseGame(width: 6, height: 3, spawn: GridPos(0, 1), exit: GridPos(5, 1))
    let startLives = g.lives
    g.spawnEnemy(hp: 50, speed: 5.0, bounty: 10)
    for _ in 0..<120 {
        g.step(dt: 1.0 / 30.0)
    }
    check(g.lives == startLives - 1 && g.totalLeaks == 1 && g.enemies.isEmpty,
          "Leaked enemy must subtract 1 life and clear from active list (lives=\(g.lives), leaks=\(g.totalLeaks))")
}

// 9. Wave completion awards kill bounties + clear bounty
do {
    var g = TowerDefenseGame(width: 10, height: 5, spawn: GridPos(0, 2), exit: GridPos(9, 2))
    g.gold = 200
    _ = g.placeTower(at: GridPos(4, 1))
    _ = g.upgradeTower(id: 1)
    let goldBeforeWave = g.gold
    let wave = WaveSpec(waveNumber: 1, enemyCount: 4, enemyHp: 35, enemySpeed: 1.5, killBounty: 12, spawnInterval: 0.7, clearBounty: 40)
    let rep = g.runWave(wave)
    let expectedGold = goldBeforeWave + 4 * 12 + 40
    check(rep.livesRemaining == 20 && g.gold == expectedGold && g.totalKills == 4,
          "Clean wave clear must award kill bounties + clear bounty (got gold=\(g.gold), expected=\(expectedGold))")
}

// 10 & 11. Greedy bot clears 8-wave showcase scenario with lives intact while zero-tower run leaks all lives
var botReports: [WaveReport] = []
var botFinalLives = 0
var botFinalTowers = 0
var botFinalPathLen = 0
var botFinalDps = 0.0
var zeroTowerLives = 0
do {
    var botGame = TowerDefenseGame.makeShowcaseMap()
    let bot = GreedyDefenseBot()
    let waves = makeDefaultWaves(count: 8)
    for w in waves {
        bot.spendGold(on: &botGame)
        botReports.append(botGame.runWave(w))
    }
    botFinalLives = botGame.lives
    botFinalTowers = botGame.towers.count
    botFinalPathLen = botGame.currentPath.count
    botFinalDps = botGame.totalTowerDps

    var emptyGame = TowerDefenseGame.makeShowcaseMap()
    for w in waves.prefix(6) {
        _ = emptyGame.runWave(w)
    }
    zeroTowerLives = emptyGame.lives

    let wave6Lives = botReports[5].livesRemaining
    check(wave6Lives >= 15 && botFinalLives > 0,
          "Greedy bot must clear 6-wave and 8-wave scenarios with lives intact (w6=\(wave6Lives), w8=\(botFinalLives))")
    check(zeroTowerLives == 0,
          "Zero-tower baseline must leak all lives (got \(zeroTowerLives) remaining)")
}

// 12. Determinism across identical full 8-wave bot simulations
do {
    func runFull() -> (Int, Int, Int, Int, Double) {
        var g = TowerDefenseGame.makeShowcaseMap()
        let bot = GreedyDefenseBot()
        for w in makeDefaultWaves(count: 8) {
            bot.spendGold(on: &g)
            _ = g.runWave(w)
        }
        return (g.lives, g.gold, g.totalKills, g.currentPath.count, g.totalTowerDps)
    }
    let a = runFull()
    let b = runFull()
    check(a == b, "Full 8-wave bot simulation must be bit-for-bit deterministic")
}

print(String(format: "8-wave bot: lives=%d/20 towers=%d totalDPS=%.1f pathLen=%d | zero-tower lives=%d/20",
             botFinalLives, botFinalTowers, botFinalDps, botFinalPathLen, zeroTowerLives))
print("Passed \(checksPassed) checks - all checks PASS")
