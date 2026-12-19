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

// 1. Floor map always has a valid path from start to boss across 30 seeds
do {
    var allValid = true
    for s in 1...30 {
        let map = FloorMap.generate(seed: UInt64(s * 97))
        if !map.hasValidPathToBoss() || map.nodes[map.startId].type != .start || map.nodes[map.bossId].type != .boss {
            allValid = false
            break
        }
    }
    check(allValid, "All 30 generated floor maps must have valid start-to-boss paths")
}

// 2. Combat resolves deterministically
do {
    var p1 = PlayerStats()
    p1.relics = [.emberBlade, .kindlingLens, .bloodVial]
    var p2 = p1
    let enemy = Enemy(name: "TestDummy", hp: 120, maxHp: 120, attack: 10, goldReward: 30)
    let r1 = resolveCombat(player: &p1, enemy: enemy)
    let r2 = resolveCombat(player: &p2, enemy: enemy)
    check(r1.won == r2.won && r1.turns == r2.turns && r1.totalDamageDealt == r2.totalDamageDealt && p1 == p2,
          "Combat resolution must be completely deterministic")
}

// 3. Relic hooks execute in exact deterministic acquisition order
do {
    var p = PlayerStats()
    p.relics = [.cinderAura, .ironPlate, .emberBlade, .kindlingLens, .bloodVial]
    let foe = Enemy(name: "OrderCheck", hp: 20, maxHp: 20, attack: 5, goldReward: 10)
    let res = resolveCombat(player: &p, enemy: foe)
    let expectedPrefix = [
        "turnStart:cinderAura",
        "turnStart:ironPlate",
        "burnTick:2",
        "attack:emberBlade",
        "attack:kindlingLensCrit",
        "kill:bloodVial",
    ]
    check(res.hookLog == expectedPrefix,
          "Relic hooks must fire in deterministic acquisition order (got \(res.hookLog))")
}

// 4. Two-relic synergy (emberBlade + kindlingLens) deals strictly more DPS than sum of individual boosts
var baseDps = 0.0
var emberOnlyDps = 0.0
var lensOnlyDps = 0.0
var synergyDps = 0.0
do {
    let target = Enemy(name: "BossDummy", hp: 220, maxHp: 220, attack: 4, goldReward: 0)

    var pBase = PlayerStats(); pBase.hp = 500; pBase.maxHp = 500
    baseDps = resolveCombat(player: &pBase, enemy: target).dps

    var pEmber = PlayerStats(); pEmber.hp = 500; pEmber.maxHp = 500; pEmber.relics = [.emberBlade]
    emberOnlyDps = resolveCombat(player: &pEmber, enemy: target).dps

    var pLens = PlayerStats(); pLens.hp = 500; pLens.maxHp = 500; pLens.relics = [.kindlingLens]
    lensOnlyDps = resolveCombat(player: &pLens, enemy: target).dps

    var pSyn = PlayerStats(); pSyn.hp = 500; pSyn.maxHp = 500; pSyn.relics = [.emberBlade, .kindlingLens]
    synergyDps = resolveCombat(player: &pSyn, enemy: target).dps

    let additiveExpected = baseDps + (emberOnlyDps - baseDps) + (lensOnlyDps - baseDps)
    check(synergyDps > additiveExpected * 1.4,
          "Synergy DPS (\(synergyDps)) must substantially exceed additive sum (\(additiveExpected))")
}

// 5. Shop deducts exact gold and rejects unaffordable purchases without mutating state
do {
    var run = RoguelikeRun(seed: 123)
    run.player.gold = 50
    var cheap = ShopOffer(kind: .attackUpgrade(3), cost: 40)
    var pricey = ShopOffer(kind: .relic(.emberBlade), cost: 55)

    let boughtPricey = run.buyShopOffer(&pricey)
    let boughtCheap = run.buyShopOffer(&cheap)
    let boughtCheapAgain = run.buyShopOffer(&cheap)

    check(!boughtPricey && boughtCheap && !boughtCheapAgain &&
          run.player.gold == 10 && run.player.attack == 13 && run.player.relics.isEmpty,
          "Shop must reject unaffordable/duplicate items and deduct exact gold (gold=\(run.player.gold), atk=\(run.player.attack))")
}

// 6. Rest room heals player strictly clamped to maxHp
do {
    var run = RoguelikeRun(seed: 456)
    run.player.hp = run.player.maxHp - 8
    let healed1 = run.applyRestHeal()
    let hp1 = run.player.hp
    run.player.hp = 20
    let healed2 = run.applyRestHeal()
    check(healed1 == 8 && hp1 == run.player.maxHp && healed2 >= 22 && run.player.hp <= run.player.maxHp,
          "Rest heal must clamp cleanly to maxHp (h1=\(healed1), hp1=\(hp1), h2=\(healed2))")
}

// 7. Player death transitions run to .defeat and blocks further actions, while resetRun restores clean state
do {
    var run = RoguelikeRun(seed: 777)
    run.player.hp = 1
    run.player.attack = 1
    run.player.armor = 0
    // Pick a combat node on floor 1
    let combatNode = run.availableNextNodeIds().first { run.map.nodes[$0].type == .combat } ?? run.availableNextNodeIds()[0]
    _ = run.enterNode(combatNode)
    let statusAfterDeath = run.status
    let canMoveAfterDeath = !run.availableNextNodeIds().isEmpty
    run.resetRun()
    check(statusAfterDeath == .defeat && !canMoveAfterDeath &&
          run.status == .inProgress && run.player.hp == run.player.maxHp && run.currentNodeId == run.map.startId,
          "Death must enter .defeat and lock actions; resetRun must restore initial state")
}

// 8. Boss kill transitions run to .victory and locks further progression
do {
    var run = RoguelikeRun(seed: 888)
    run.player.attack = 45
    run.player.hp = 150
    run.player.maxHp = 150
    run.player.relics = [.emberBlade, .kindlingLens, .bloodVial]
    while run.status == .inProgress {
        let nexts = run.availableNextNodeIds()
        guard let next = nexts.first else { break }
        run.enterNode(next)
    }
    check(run.status == .victory && run.currentNodeId == run.map.bossId && run.availableNextNodeIds().isEmpty,
          "Defeating boss must end run in .victory (got \(run.status))")
}

// 9 & 10. 100-seed Monte Carlo comparison: synergy-builder significantly outperforms bare runs
var synergyWins = 0
var bareWins = 0
var synergyAvgRelics = 0.0
var synergyAvgRemainingHp = 0.0
let totalSeeds = 100
for i in 0..<totalSeeds {
    let s = UInt64(30000 + i * 79)
    let rSyn = simulateBotRun(seed: s, strategy: .synergyBuilder)
    let rBare = simulateBotRun(seed: s, strategy: .bareNoRelics)
    if rSyn.status == .victory {
        synergyWins += 1
        synergyAvgRemainingHp += Double(rSyn.player.hp)
    }
    if rBare.status == .victory {
        bareWins += 1
    }
    synergyAvgRelics += Double(rSyn.player.relics.count)
}
synergyAvgRelics /= Double(totalSeeds)
if synergyWins > 0 { synergyAvgRemainingHp /= Double(synergyWins) }

check(synergyWins >= 65,
      "Synergy-building bot should achieve high win rate over 100 seeds (got \(synergyWins)%)")
check(synergyWins >= bareWins + 35,
      "Synergy builds must significantly outperform bare runs (synergy=\(synergyWins)%, bare=\(bareWins)%)")

// 11. Full run determinism across identical seeds
do {
    let a = simulateBotRun(seed: 424242, strategy: .synergyBuilder)
    let b = simulateBotRun(seed: 424242, strategy: .synergyBuilder)
    check(a.status == b.status && a.player == b.player && a.roomsCleared == b.roomsCleared && a.combatsWon == b.combatsWon,
          "Identical seed bot runs must produce identical final run state")
}

// 12. Invalid node transition (non-adjacent node) is rejected cleanly
do {
    var run = RoguelikeRun(seed: 999)
    let jumpedToBoss = run.enterNode(run.map.bossId)
    check(!jumpedToBoss && run.currentNodeId == run.map.startId,
          "Entering a non-adjacent node (jumping straight to boss) must be rejected")
}

print(String(format: "DPS base=%.1f ember=%.1f lens=%.1f synergy=%.1f | 100-seed wins: synergy=%d%% bare=%d%% avgRelics=%.2f",
             baseDps, emberOnlyDps, lensOnlyDps, synergyDps, synergyWins, bareWins, synergyAvgRelics))
print("Passed \(checksPassed) checks - all checks PASS")
