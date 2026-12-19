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

    public mutating func nextInt(upperBound: Int) -> Int {
        precondition(upperBound > 0)
        return Int(nextUInt64() % UInt64(upperBound))
    }

    public mutating func nextRange(_ low: Int, _ high: Int) -> Int {
        if high <= low { return low }
        return low + nextInt(upperBound: high - low + 1)
    }
}

public enum RoomType: String, Equatable {
    case start
    case combat
    case elite
    case shop
    case rest
    case treasure
    case boss
}

public struct MapNode: Equatable {
    public let id: Int
    public let floor: Int
    public let column: Int
    public let type: RoomType
    public var nextIds: [Int]
}

public struct FloorMap: Equatable {
    public let nodes: [MapNode]
    public let startId: Int
    public let bossId: Int

    public static func generate(seed: UInt64, floors: Int = 7) -> FloorMap {
        precondition(floors >= 3)
        var rng = SplitMix64(seed: seed ^ 0x51A7F00D)
        var nodes: [MapNode] = []
        var floorBuckets: [[Int]] = []

        // Floor 0: Start
        nodes.append(MapNode(id: 0, floor: 0, column: 1, type: .start, nextIds: []))
        floorBuckets.append([0])

        // Middle floors: 2 to 3 nodes per floor with curated role spread
        for f in 1..<(floors - 1) {
            let count = (f == 1 || f == floors - 2) ? 3 : (2 + rng.nextInt(upperBound: 2))
            var ids: [Int] = []
            for c in 0..<count {
                let rType: RoomType
                if f == 1 {
                    // First real choice: combat, treasure, or combat
                    rType = (c == 1) ? .treasure : .combat
                } else if f == floors - 2 {
                    // Pre-boss floor always offers a rest, a shop, and an elite
                    let preBoss: [RoomType] = [.rest, .shop, .elite]
                    rType = preBoss[c % preBoss.count]
                } else {
                    let roll = rng.nextInt(upperBound: 100)
                    if roll < 34 { rType = .combat }
                    else if roll < 54 { rType = .elite }
                    else if roll < 72 { rType = .shop }
                    else if roll < 86 { rType = .rest }
                    else { rType = .treasure }
                }
                let id = nodes.count
                nodes.append(MapNode(id: id, floor: f, column: c, type: rType, nextIds: []))
                ids.append(id)
            }
            floorBuckets.append(ids)
        }

        // Final floor: Boss
        let bossId = nodes.count
        nodes.append(MapNode(id: bossId, floor: floors - 1, column: 1, type: .boss, nextIds: []))
        floorBuckets.append([bossId])

        // Wire forward edges ensuring every node has >= 1 outgoing and >= 1 incoming edge
        for f in 0..<(floors - 1) {
            let curr = floorBuckets[f]
            let next = floorBuckets[f + 1]
            var incomingCount = Dictionary(uniqueKeysWithValues: next.map { ($0, 0) })

            for (idx, src) in curr.enumerated() {
                // Always connect to proportional target + optionally an adjacent branch
                let primaryTarget = next[min(next.count - 1, (idx * next.count) / max(1, curr.count))]
                var edges: [Int] = [primaryTarget]
                incomingCount[primaryTarget, default: 0] += 1

                if next.count > 1 {
                    let alt = next[(idx + 1 + rng.nextInt(upperBound: next.count - 1)) % next.count]
                    if !edges.contains(alt) {
                        edges.append(alt)
                        incomingCount[alt, default: 0] += 1
                    }
                }
                edges.sort()
                nodes[src].nextIds = edges
            }

            // Guarantee no orphan nodes on next floor
            for dst in next where incomingCount[dst, default: 0] == 0 {
                let src = curr[rng.nextInt(upperBound: curr.count)]
                if !nodes[src].nextIds.contains(dst) {
                    nodes[src].nextIds.append(dst)
                    nodes[src].nextIds.sort()
                }
            }
        }

        return FloorMap(nodes: nodes, startId: 0, bossId: bossId)
    }

    public func hasValidPathToBoss() -> Bool {
        var visited: Set<Int> = [startId]
        var queue: [Int] = [startId]
        var head = 0
        while head < queue.count {
            let u = queue[head]
            head += 1
            if u == bossId { return true }
            for v in nodes[u].nextIds {
                if !visited.contains(v) {
                    visited.insert(v)
                    queue.append(v)
                }
            }
        }
        return false
    }
}

public enum RelicKind: String, CaseIterable, Equatable {
    case emberBlade     // onAttack: +1 dmg, +2 burn stacks
    case kindlingLens   // onAttack: if enemy burning -> 2x crit + 2 dmg per burn stack
    case cinderAura     // onTurnStart: apply +1 burn stack before attack
    case bloodVial      // onKill: heal +8 HP
    case ironPlate      // onTurnStart: +3 turn shield; onRoomClear: +2 maxHP
    case merchantCoin   // onRoomClear: +15 gold
}

public struct PlayerStats: Equatable {
    public var hp: Int = 70
    public var maxHp: Int = 70
    public var attack: Int = 10
    public var armor: Int = 2
    public var gold: Int = 55
    public var relics: [RelicKind] = []

    public init() {}

    public mutating func heal(_ amount: Int) {
        hp = min(maxHp, hp + max(0, amount))
    }
}

public struct Enemy: Equatable {
    public let name: String
    public var hp: Int
    public let maxHp: Int
    public let attack: Int
    public let goldReward: Int
    public var burnStacks: Int = 0
}

public struct CombatContext {
    public var player: PlayerStats
    public var enemy: Enemy
    public var turn: Int = 0
    public var turnShield: Int = 0
    public var totalDamageDealt: Int = 0
    public var hookLog: [String] = []
}

public struct RelicHookEngine {
    public static func runTurnStart(ctx: inout CombatContext) {
        ctx.turnShield = 0
        for relic in ctx.player.relics {
            switch relic {
            case .cinderAura:
                ctx.enemy.burnStacks += 1
                ctx.hookLog.append("turnStart:cinderAura")
            case .ironPlate:
                ctx.turnShield += 3
                ctx.hookLog.append("turnStart:ironPlate")
            default:
                break
            }
        }
        // Burn damage ticks at turn start after turn-start relics
        if ctx.enemy.burnStacks > 0 {
            let burnDmg = ctx.enemy.burnStacks * 2
            ctx.enemy.hp = max(0, ctx.enemy.hp - burnDmg)
            ctx.totalDamageDealt += burnDmg
            ctx.enemy.burnStacks = max(0, ctx.enemy.burnStacks - 1)
            ctx.hookLog.append("burnTick:\(burnDmg)")
        }
    }

    public static func runAttack(ctx: inout CombatContext, baseDamage: Int) -> Int {
        var dmg = baseDamage
        for relic in ctx.player.relics {
            switch relic {
            case .emberBlade:
                dmg += 1
                ctx.enemy.burnStacks += 2
                ctx.hookLog.append("attack:emberBlade")
            case .kindlingLens:
                if ctx.enemy.burnStacks > 0 {
                    dmg = dmg * 2 + ctx.enemy.burnStacks * 2
                    ctx.hookLog.append("attack:kindlingLensCrit")
                } else {
                    ctx.hookLog.append("attack:kindlingLensIdle")
                }
            default:
                break
            }
        }
        return dmg
    }

    public static func runKill(ctx: inout CombatContext) {
        for relic in ctx.player.relics {
            if relic == .bloodVial {
                ctx.player.heal(8)
                ctx.hookLog.append("kill:bloodVial")
            }
        }
    }

    public static func runRoomClear(player: inout PlayerStats) {
        for relic in player.relics {
            switch relic {
            case .ironPlate:
                player.maxHp += 2
                player.heal(2)
            case .merchantCoin:
                player.gold += 15
            default:
                break
            }
        }
    }
}

public struct CombatResult {
    public let won: Bool
    public let turns: Int
    public let totalDamageDealt: Int
    public let dps: Double
    public let hookLog: [String]
}

public func resolveCombat(player: inout PlayerStats, enemy: Enemy, maxTurns: Int = 50) -> CombatResult {
    var ctx = CombatContext(player: player, enemy: enemy)
    while ctx.player.hp > 0 && ctx.enemy.hp > 0 && ctx.turn < maxTurns {
        ctx.turn += 1
        RelicHookEngine.runTurnStart(ctx: &ctx)
        if ctx.enemy.hp <= 0 {
            RelicHookEngine.runKill(ctx: &ctx)
            break
        }

        let dealt = RelicHookEngine.runAttack(ctx: &ctx, baseDamage: ctx.player.attack)
        ctx.enemy.hp = max(0, ctx.enemy.hp - dealt)
        ctx.totalDamageDealt += dealt

        if ctx.enemy.hp <= 0 {
            RelicHookEngine.runKill(ctx: &ctx)
            break
        }

        let mitigated = max(1, ctx.enemy.attack - ctx.player.armor - ctx.turnShield)
        ctx.player.hp = max(0, ctx.player.hp - mitigated)
    }

    player = ctx.player
    let won = (ctx.enemy.hp <= 0 && ctx.player.hp > 0)
    let dps = Double(ctx.totalDamageDealt) / Double(max(1, ctx.turn))
    return CombatResult(won: won, turns: ctx.turn, totalDamageDealt: ctx.totalDamageDealt, dps: dps, hookLog: ctx.hookLog)
}

public enum ShopOfferKind: Equatable {
    case relic(RelicKind)
    case attackUpgrade(Int)
    case maxHpTonic(Int)
}

public struct ShopOffer: Equatable {
    public let kind: ShopOfferKind
    public let cost: Int
    public var purchased: Bool = false
}

public enum RunStatus: String, Equatable {
    case inProgress
    case victory
    case defeat
}

public struct RoguelikeRun {
    public let seed: UInt64
    public let map: FloorMap
    public var player: PlayerStats
    public var currentNodeId: Int
    public var status: RunStatus = .inProgress
    public var roomsCleared: Int = 0
    public var combatsWon: Int = 0
    private var rng: SplitMix64

    public init(seed: UInt64, floors: Int = 7) {
        self.seed = seed
        self.map = FloorMap.generate(seed: seed, floors: floors)
        self.player = PlayerStats()
        self.currentNodeId = map.startId
        self.rng = SplitMix64(seed: seed ^ 0xCAFEBABE)
    }

    public mutating func resetRun(newSeed: UInt64? = nil) {
        self = RoguelikeRun(seed: newSeed ?? seed)
    }

    public func availableNextNodeIds() -> [Int] {
        guard status == .inProgress else { return [] }
        return map.nodes[currentNodeId].nextIds
    }

    public mutating func buyShopOffer(_ offer: inout ShopOffer) -> Bool {
        guard status == .inProgress, !offer.purchased, player.gold >= offer.cost else {
            return false
        }
        player.gold -= offer.cost
        offer.purchased = true
        switch offer.kind {
        case .relic(let r):
            if !player.relics.contains(r) {
                player.relics.append(r)
            }
        case .attackUpgrade(let bonus):
            player.attack += bonus
        case .maxHpTonic(let bonus):
            player.maxHp += bonus
            player.heal(bonus)
        }
        return true
    }

    public mutating func applyRestHeal() -> Int {
        guard status == .inProgress else { return 0 }
        let before = player.hp
        let healAmt = max(22, Int(Double(player.maxHp) * 0.35))
        player.heal(healAmt)
        return player.hp - before
    }

    public mutating func generateShopOffers() -> [ShopOffer] {
        let priority: [RelicKind] = [.emberBlade, .kindlingLens, .cinderAura, .bloodVial, .ironPlate, .merchantCoin]
        let missing = priority.filter { !player.relics.contains($0) }
        var offers: [ShopOffer] = []
        if !missing.isEmpty {
            // Offer the highest-priority missing relic plus one random other missing relic
            offers.append(ShopOffer(kind: .relic(missing[0]), cost: 50))
            if missing.count > 1 {
                let second = missing[1 + rng.nextInt(upperBound: missing.count - 1)]
                offers.append(ShopOffer(kind: .relic(second), cost: 50))
            }
        }
        offers.append(ShopOffer(kind: .attackUpgrade(3), cost: 38))
        offers.append(ShopOffer(kind: .maxHpTonic(16), cost: 32))
        return offers
    }

    private mutating func makeEnemy(type: RoomType, floor: Int) -> Enemy {
        switch type {
        case .combat:
            let hp = 24 + floor * 6 + rng.nextRange(0, 6)
            let atk = 7 + floor * 2 + rng.nextRange(0, 2)
            return Enemy(name: "Raider_F\(floor)", hp: hp, maxHp: hp, attack: atk, goldReward: 28 + floor * 5)
        case .elite:
            let hp = 38 + floor * 8 + rng.nextRange(0, 8)
            let atk = 10 + floor * 2 + rng.nextRange(0, 2)
            return Enemy(name: "Warden_F\(floor)", hp: hp, maxHp: hp, attack: atk, goldReward: 50 + floor * 6)
        case .boss:
            let hp = 116 + rng.nextRange(0, 12)
            let atk = 15 + rng.nextRange(0, 2)
            return Enemy(name: "ObsidianLord", hp: hp, maxHp: hp, attack: atk, goldReward: 150)
        default:
            return Enemy(name: "Dummy", hp: 10, maxHp: 10, attack: 1, goldReward: 0)
        }
    }

    private mutating func grantUnownedRelic(preferSynergy: Bool) {
        let preferredOrder: [RelicKind] = [.emberBlade, .kindlingLens, .cinderAura, .bloodVial, .ironPlate, .merchantCoin]
        let pool = preferredOrder.filter { !player.relics.contains($0) }
        guard !pool.isEmpty else {
            player.gold += 30
            return
        }
        if preferSynergy {
            // Pick highest priority synergy piece missing
            player.relics.append(pool[0])
        } else {
            player.relics.append(pool[rng.nextInt(upperBound: pool.count)])
        }
    }

    @discardableResult
    public mutating func enterNode(_ nodeId: Int, preferSynergyShop: Bool = true, allowPurchases: Bool = true) -> Bool {
        guard status == .inProgress else { return false }
        guard map.nodes[currentNodeId].nextIds.contains(nodeId) else { return false }

        currentNodeId = nodeId
        let node = map.nodes[nodeId]

        switch node.type {
        case .combat, .elite, .boss:
            let enemy = makeEnemy(type: node.type, floor: node.floor)
            let res = resolveCombat(player: &player, enemy: enemy)
            if !res.won {
                status = .defeat
                return false
            }
            combatsWon += 1
            player.gold += enemy.goldReward
            RelicHookEngine.runRoomClear(player: &player)
            if node.type == .elite && allowPurchases {
                grantUnownedRelic(preferSynergy: preferSynergyShop)
            }
            roomsCleared += 1
            if node.type == .boss {
                status = .victory
            }
            return true

        case .rest:
            _ = applyRestHeal()
            roomsCleared += 1
            return true

        case .treasure:
            player.gold += 30
            if allowPurchases {
                grantUnownedRelic(preferSynergy: preferSynergyShop)
            }
            roomsCleared += 1
            return true

        case .shop:
            if allowPurchases {
                var offers = generateShopOffers()
                // Buy synergy relic first if affordable, then attack upgrade, then tonic
                for i in offers.indices {
                    if case .relic = offers[i].kind {
                        _ = buyShopOffer(&offers[i])
                    }
                }
                for i in offers.indices {
                    if case .attackUpgrade = offers[i].kind {
                        _ = buyShopOffer(&offers[i])
                    }
                }
                if player.hp < Int(Double(player.maxHp) * 0.7) {
                    for i in offers.indices {
                        if case .maxHpTonic = offers[i].kind {
                            _ = buyShopOffer(&offers[i])
                        }
                    }
                }
            }
            roomsCleared += 1
            return true

        case .start:
            return true
        }
    }
}

public enum RunBotStrategy {
    case synergyBuilder
    case bareNoRelics
}

public func simulateBotRun(seed: UInt64, strategy: RunBotStrategy) -> RoguelikeRun {
    var run = RoguelikeRun(seed: seed)
    while run.status == .inProgress {
        let nexts = run.availableNextNodeIds()
        guard !nexts.isEmpty else { break }

        let chosen: Int
        if strategy == .synergyBuilder {
            chosen = nexts.max { a, b in
                scoreNodeForSynergy(run.map.nodes[a], player: run.player) <
                scoreNodeForSynergy(run.map.nodes[b], player: run.player)
            } ?? nexts[0]
            run.enterNode(chosen, preferSynergyShop: true, allowPurchases: true)
        } else {
            // Bare run: no relics or shop upgrades, still rests when hurt
            chosen = nexts.max { a, b in
                scoreNodeForBare(run.map.nodes[a], player: run.player) <
                scoreNodeForBare(run.map.nodes[b], player: run.player)
            } ?? nexts[0]
            run.enterNode(chosen, preferSynergyShop: false, allowPurchases: false)
        }
    }
    return run
}

private func scoreNodeForSynergy(_ node: MapNode, player: PlayerStats) -> Int {
    let lowHp = Double(player.hp) / Double(max(1, player.maxHp)) < 0.58
    switch node.type {
    case .boss: return 100
    case .rest: return lowHp ? 90 : 25
    case .treasure: return 85
    case .shop: return player.gold >= 40 ? 75 : 20
    case .elite: return lowHp ? 10 : 70
    case .combat: return 45
    case .start: return 0
    }
}

private func scoreNodeForBare(_ node: MapNode, player: PlayerStats) -> Int {
    let lowHp = Double(player.hp) / Double(max(1, player.maxHp)) < 0.70
    switch node.type {
    case .boss: return 100
    case .rest: return lowHp ? 95 : 60
    case .shop: return 50
    case .treasure: return 45
    case .combat: return 35
    case .elite: return 5
    case .start: return 0
    }
}
