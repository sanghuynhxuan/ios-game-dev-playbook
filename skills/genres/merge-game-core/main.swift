import Foundation

var passedChecks = 0

func check(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
    passedChecks += 1
}

func runStats() {
    let seeds = 20
    var totalSpawns = 0
    var totalMerges = 0
    var totalCoins = 0
    var maxComboOverall = 0
    var totalSimSec = 0.0
    var deadlocks = 0

    let t0 = Date()
    for i in 1...seeds {
        var game = MergeGame(cols: 6, rows: 5, seed: UInt64(i * 3571))
        let summary = game.runGreedyBot(targetOrders: 10)
        totalSpawns += summary.totalSpawns
        totalMerges += summary.totalMerges
        totalCoins += summary.coinsEarned
        if summary.maxCombo > maxComboOverall { maxComboOverall = summary.maxCombo }
        totalSimSec += summary.simulatedSeconds
        if summary.deadlocked { deadlocks += 1 }
    }
    let elapsedMs = Date().timeIntervalSince(t0) * 1000.0
    print(String(format: "STATS runs=%d targetOrders=10 avgSpawns=%.1f avgMerges=%.1f avgCoins=%.1f maxCombo=%d avgSimSec=%.1fs deadlocks=%d totalMs=%.2f",
                 seeds,
                 Double(totalSpawns) / Double(seeds),
                 Double(totalMerges) / Double(seeds),
                 Double(totalCoins) / Double(seeds),
                 maxComboOverall,
                 totalSimSec / Double(seeds),
                 deadlocks,
                 elapsedMs))
}

if CommandLine.arguments.contains("--stats") {
    runStats()
    exit(0)
}

// MARK: - Verification Checks

// 1. Two equal tier-1 items merge into tier-2 at destination, leaving source empty
do {
    var game = MergeGame(cols: 6, rows: 5, seed: 10)
    game.setItem(MergeItem(category: .bakery, tier: 1), at: BoardPos(0, 0))
    game.setItem(MergeItem(category: .bakery, tier: 1), at: BoardPos(1, 0))
    let outcome = game.merge(from: BoardPos(0, 0), to: BoardPos(1, 0))
    let ok = outcome != nil
        && outcome?.mergedItem == MergeItem(category: .bakery, tier: 2)
        && game.item(at: BoardPos(0, 0)) == nil
        && game.item(at: BoardPos(1, 0)) == MergeItem(category: .bakery, tier: 2)
    check(ok, "merging two equal tier-1 items must create tier-2 at destination and clear source")
}

// 2. Mismatched tier or mismatched category items cannot merge
do {
    var game = MergeGame(cols: 6, rows: 5, seed: 10)
    game.setItem(MergeItem(category: .bakery, tier: 1), at: BoardPos(0, 0))
    game.setItem(MergeItem(category: .bakery, tier: 2), at: BoardPos(1, 0))
    game.setItem(MergeItem(category: .coffee, tier: 1), at: BoardPos(2, 0))
    let diffTier = game.merge(from: BoardPos(0, 0), to: BoardPos(1, 0))
    let diffCat = game.merge(from: BoardPos(0, 0), to: BoardPos(2, 0))
    let sameCell = game.merge(from: BoardPos(0, 0), to: BoardPos(0, 0))
    check(diffTier == nil && diffCat == nil && sameCell == nil && game.occupiedCount == 3,
          "mismatched tier, mismatched category, and self-merge must all be rejected")
}

// 3. Max-tier items refuse further merge
do {
    var cfg = SpawnerConfig()
    cfg.maxTier = 4
    var game = MergeGame(cols: 6, rows: 5, config: cfg, seed: 10)
    game.setItem(MergeItem(category: .tools, tier: 4), at: BoardPos(0, 0))
    game.setItem(MergeItem(category: .tools, tier: 4), at: BoardPos(1, 0))
    let res = game.merge(from: BoardPos(0, 0), to: BoardPos(1, 0))
    check(res == nil && game.item(at: BoardPos(0, 0))?.tier == 4 && game.item(at: BoardPos(1, 0))?.tier == 4,
          "max-tier items must refuse further merge")
}

// 4. Chain-merge combo tracker escalates on rapid merges and resets after combo window expires
do {
    var game = MergeGame(cols: 6, rows: 5, seed: 10)
    for c in 0..<4 {
        game.setItem(MergeItem(category: .coffee, tier: 1), at: BoardPos(c, 0))
    }
    let m1 = game.merge(from: BoardPos(0, 0), to: BoardPos(1, 0)) // tier 2 at (1,0), combo=1
    game.step(dt: 1.0) // within 4.0s window
    let m2 = game.merge(from: BoardPos(2, 0), to: BoardPos(3, 0)) // tier 2 at (3,0), combo=2, bonus > 0
    game.step(dt: 1.0)
    let m3 = game.merge(from: BoardPos(1, 0), to: BoardPos(3, 0)) // tier 3 at (3,0), combo=3, larger bonus
    game.step(dt: 5.0) // exceeds 4.0s window -> resets combo to 0
    let ok = m1?.comboCount == 1 && m1?.comboBonusCoins == 0
        && m2?.comboCount == 2 && (m2?.comboBonusCoins ?? 0) > 0
        && m3?.comboCount == 3 && (m3?.comboBonusCoins ?? 0) > (m2?.comboBonusCoins ?? 0)
        && game.comboCount == 0
    check(ok, "rapid chain merges must increment combo and bonus coins, then reset after window expires")
}

// 5. Spawner deducts energy on each spawn and stops at 0 energy
do {
    var cfg = SpawnerConfig()
    cfg.maxEnergy = 3
    cfg.energyCostPerSpawn = 1
    var game = MergeGame(cols: 6, rows: 5, config: cfg, seed: 11)
    let p1 = game.spawnItem(category: .bakery)
    let p2 = game.spawnItem(category: .bakery)
    let p3 = game.spawnItem(category: .bakery)
    let p4 = game.spawnItem(category: .bakery)
    check(p1 != nil && p2 != nil && p3 != nil && p4 == nil && game.energy == 0 && game.occupiedCount == 3,
          "spawner must deduct energy per spawn and refuse spawning at 0 energy")
}

// 6. Energy regenerates accurately over dt and clamps to maxEnergy
do {
    var cfg = SpawnerConfig()
    cfg.maxEnergy = 5
    cfg.energyRechargeSeconds = 2.0
    var game = MergeGame(cols: 6, rows: 5, config: cfg, seed: 11)
    game.energy = 1
    game.step(dt: 1.5) // still 1 (0.5s short)
    let eAfter15 = game.energy
    game.step(dt: 3.0) // total 4.5s -> +2 energy => 3, remainder 0.5s
    let eAfter45 = game.energy
    game.step(dt: 30.0) // far past max -> clamped to 5
    check(eAfter15 == 1 && eAfter45 == 3 && game.energy == 5 && game.energyRechargeAccumulator == 0.0,
          "energy recharge must accumulate fractional dt and clamp cleanly to maxEnergy")
}

// 7. Order fulfillment removes required items and grants exact coin reward
do {
    var game = MergeGame(cols: 6, rows: 5, seed: 12)
    game.setItem(MergeItem(category: .bakery, tier: 2), at: BoardPos(0, 0))
    game.setItem(MergeItem(category: .coffee, tier: 3), at: BoardPos(2, 1))
    game.setItem(MergeItem(category: .tools, tier: 1), at: BoardPos(4, 2))
    game.orders = [
        CustomerOrder(id: 1, requirements: [
            MergeItem(category: .bakery, tier: 2),
            MergeItem(category: .coffee, tier: 3),
        ], coinReward: 75)
    ]
    let ok = game.fulfillOrder(at: 0)
    check(ok && game.coins == 75 && game.ordersCompleted == 1 && game.orders.isEmpty
          && game.item(at: BoardPos(0, 0)) == nil
          && game.item(at: BoardPos(2, 1)) == nil
          && game.item(at: BoardPos(4, 2)) == MergeItem(category: .tools, tier: 1),
          "fulfilling an order must remove exact required items, keep unrelated items, and award coins")
}

// 8. Incomplete order is rejected without modifying board or coins
do {
    var game = MergeGame(cols: 6, rows: 5, seed: 12)
    game.setItem(MergeItem(category: .bakery, tier: 2), at: BoardPos(0, 0))
    // Order requires TWO tier-2 bakery items, but board only has ONE
    game.orders = [
        CustomerOrder(id: 1, requirements: [
            MergeItem(category: .bakery, tier: 2),
            MergeItem(category: .bakery, tier: 2),
        ], coinReward: 50)
    ]
    let ok = game.fulfillOrder(at: 0)
    check(!ok && game.coins == 0 && game.orders.count == 1 && game.item(at: BoardPos(0, 0)) != nil,
          "incomplete order (missing duplicate requirement) must be rejected without mutating board or coins")
}

// 9. Board-full deadlock detector returns false when board is full but has a mergeable pair
do {
    // 3x2 = 6 cells filled with distinct items EXCEPT two matching (bakery, 1)
    var game = MergeGame(cols: 3, rows: 2, seed: 13)
    let items: [MergeItem] = [
        MergeItem(category: .bakery, tier: 1),
        MergeItem(category: .bakery, tier: 1), // mergeable pair!
        MergeItem(category: .bakery, tier: 2),
        MergeItem(category: .coffee, tier: 1),
        MergeItem(category: .coffee, tier: 2),
        MergeItem(category: .tools,  tier: 1),
    ]
    for i in 0..<6 { game.cells[i] = items[i] }
    check(game.emptyCells.isEmpty && !game.findMergeablePairs().isEmpty && !game.isDeadlocked,
          "full board with at least one mergeable pair must NOT be flagged as deadlocked")
}

// 10. Board-full deadlock detector returns true when full AND zero mergeable pairs exist
do {
    // 3x2 = 6 cells filled with 6 completely distinct items (plus max-tier duplicates also unmergeable)
    var cfg = SpawnerConfig()
    cfg.maxTier = 3
    var game = MergeGame(cols: 3, rows: 2, config: cfg, seed: 13)
    let items: [MergeItem] = [
        MergeItem(category: .bakery, tier: 1),
        MergeItem(category: .bakery, tier: 2),
        MergeItem(category: .bakery, tier: 3), // max tier
        MergeItem(category: .bakery, tier: 3), // second max tier -> cannot merge!
        MergeItem(category: .coffee, tier: 1),
        MergeItem(category: .tools,  tier: 1),
    ]
    for i in 0..<6 { game.cells[i] = items[i] }
    check(game.emptyCells.isEmpty && game.findMergeablePairs().isEmpty && game.isDeadlocked,
          "full board with no legal mergeable pairs (including max-tier items) must be flagged as deadlocked")
}

// 11. Autonomous greedy merge bot fulfills 10 consecutive customer orders without deadlocking
do {
    var game = MergeGame(cols: 6, rows: 5, seed: 2026)
    let summary = game.runGreedyBot(targetOrders: 10)
    check(summary.ordersCompleted == 10 && !summary.deadlocked && summary.coinsEarned > 0 && summary.totalMerges > 0,
          "greedy bot must complete 10 customer orders cleanly without deadlocking")
}

// 12. Determinism: identical seed produces identical bot summary and exact final board state
do {
    var g1 = MergeGame(cols: 6, rows: 5, seed: 9001)
    var g2 = MergeGame(cols: 6, rows: 5, seed: 9001)
    let s1 = g1.runGreedyBot(targetOrders: 10)
    let s2 = g2.runGreedyBot(targetOrders: 10)
    check(s1 == s2 && g1.cells == g2.cells && g1.coins == g2.coins && g1.orders == g2.orders,
          "identical seed must produce identical bot summary, coins, orders, and final board")
}

print("merge-game-core: \(passedChecks) checks, all checks PASS")
