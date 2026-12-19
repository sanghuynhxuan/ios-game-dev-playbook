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

    public mutating func nextInt(upperBound: Int) -> Int {
        guard upperBound > 0 else { return 0 }
        return Int(nextUInt64() % UInt64(upperBound))
    }

    public mutating func nextDouble() -> Double {
        Double(nextUInt64() >> 11) / Double(1 << 53)
    }
}

// MARK: - Domain Types

public enum ItemCategory: Int, CaseIterable, Hashable, Codable {
    case bakery = 0
    case coffee = 1
    case tools = 2

    public var label: String {
        switch self {
        case .bakery: return "bakery"
        case .coffee: return "coffee"
        case .tools: return "tools"
        }
    }
}

public struct MergeItem: Equatable, Hashable, Codable {
    public let category: ItemCategory
    public let tier: Int

    public init(category: ItemCategory, tier: Int) {
        self.category = category
        self.tier = tier
    }
}

public struct BoardPos: Equatable, Hashable, Comparable, Codable {
    public let col: Int
    public let row: Int

    public init(_ col: Int, _ row: Int) {
        self.col = col
        self.row = row
    }

    public static func < (lhs: BoardPos, rhs: BoardPos) -> Bool {
        if lhs.row != rhs.row { return lhs.row < rhs.row }
        return lhs.col < rhs.col
    }
}

public struct CustomerOrder: Equatable, Codable {
    public let id: Int
    public let requirements: [MergeItem]
    public let coinReward: Int

    public init(id: Int, requirements: [MergeItem], coinReward: Int) {
        self.id = id
        self.requirements = requirements
        self.coinReward = coinReward
    }
}

public struct SpawnerConfig: Equatable {
    public var maxEnergy: Int = 20
    public var energyCostPerSpawn: Int = 1
    public var energyRechargeSeconds: Double = 2.0
    public var tier2LuckyChance: Double = 0.12
    public var maxTier: Int = 6
    public var comboWindowSeconds: Double = 4.0

    public init() {}
}

public struct MergeOutcome: Equatable {
    public let mergedItem: MergeItem
    public let comboCount: Int
    public let comboBonusCoins: Int
}

public struct BotSummary: Equatable {
    public let ordersCompleted: Int
    public let totalSpawns: Int
    public let totalMerges: Int
    public let maxCombo: Int
    public let coinsEarned: Int
    public let simulatedSeconds: Double
    public let deadlocked: Bool
    public let finalOccupiedCells: Int
}

// MARK: - Merge Board Engine

public struct MergeGame {
    public let cols: Int
    public let rows: Int
    public let config: SpawnerConfig
    public var cells: [MergeItem?]
    public var energy: Int
    public var energyRechargeAccumulator: Double = 0.0
    public var coins: Int = 0
    public var comboCount: Int = 0
    public var comboTimer: Double = 0.0
    public var maxComboSeen: Int = 0
    public var totalMerges: Int = 0
    public var totalSpawns: Int = 0
    public var ordersCompleted: Int = 0
    public var orders: [CustomerOrder] = []
    private var nextOrderID: Int = 1
    private var rng: SplitMix64

    public init(cols: Int = 6, rows: Int = 5, config: SpawnerConfig = SpawnerConfig(), seed: UInt64 = 42) {
        self.cols = cols
        self.rows = rows
        self.config = config
        self.cells = Array(repeating: nil, count: cols * rows)
        self.energy = config.maxEnergy
        self.rng = SplitMix64(seed: seed)
    }

    public func inBounds(_ p: BoardPos) -> Bool {
        p.col >= 0 && p.col < cols && p.row >= 0 && p.row < rows
    }

    private func index(_ p: BoardPos) -> Int {
        p.row * cols + p.col
    }

    public func item(at p: BoardPos) -> MergeItem? {
        guard inBounds(p) else { return nil }
        return cells[index(p)]
    }

    public mutating func setItem(_ item: MergeItem?, at p: BoardPos) {
        guard inBounds(p) else { return }
        cells[index(p)] = item
    }

    public var emptyCells: [BoardPos] {
        var out: [BoardPos] = []
        for r in 0..<rows {
            for c in 0..<cols {
                if cells[r * cols + c] == nil {
                    out.append(BoardPos(c, r))
                }
            }
        }
        return out
    }

    public var occupiedCount: Int {
        cells.reduce(0) { $0 + ($1 == nil ? 0 : 1) }
    }

    // MARK: Merge Rules & Combo Tracker

    public func canMerge(from src: BoardPos, to dst: BoardPos) -> Bool {
        guard src != dst, inBounds(src), inBounds(dst) else { return false }
        guard let a = item(at: src), let b = item(at: dst) else { return false }
        return a.category == b.category && a.tier == b.tier && a.tier < config.maxTier
    }

    /// Merges two identical `(category, tier)` items (`tier < maxTier`) into `tier + 1` at `dst`,
    /// clearing `src` and updating the chain-merge combo bonus tracker.
    @discardableResult
    public mutating func merge(from src: BoardPos, to dst: BoardPos) -> MergeOutcome? {
        guard canMerge(from: src, to: dst), let a = item(at: src) else {
            return nil
        }
        let promoted = MergeItem(category: a.category, tier: a.tier + 1)
        setItem(nil, at: src)
        setItem(promoted, at: dst)
        totalMerges += 1

        if comboTimer > 0 {
            comboCount += 1
        } else {
            comboCount = 1
        }
        comboTimer = config.comboWindowSeconds
        if comboCount > maxComboSeen { maxComboSeen = comboCount }

        // Escalating combo bonus coins starting at 2-chain merges
        let bonus = comboCount >= 2 ? (comboCount - 1) * promoted.tier : 0
        coins += bonus
        return MergeOutcome(mergedItem: promoted, comboCount: comboCount, comboBonusCoins: bonus)
    }

    /// Returns all mergeable pairs `(src, dst)` on the board in deterministic order.
    public func findMergeablePairs() -> [(BoardPos, BoardPos)] {
        var buckets: [MergeItem: [BoardPos]] = [:]
        for r in 0..<rows {
            for c in 0..<cols {
                if let it = cells[r * cols + c], it.tier < config.maxTier {
                    buckets[it, default: []].append(BoardPos(c, r))
                }
            }
        }
        var pairs: [(BoardPos, BoardPos)] = []
        let sortedKeys = buckets.keys.sorted { a, b in
            if a.category.rawValue != b.category.rawValue { return a.category.rawValue < b.category.rawValue }
            return a.tier < b.tier
        }
        for key in sortedKeys {
            let list = buckets[key]!
            if list.count >= 2 {
                pairs.append((list[0], list[1]))
            }
        }
        return pairs
    }

    /// True if and only if the board has zero empty cells AND zero mergeable pairs.
    public var isDeadlocked: Bool {
        emptyCells.isEmpty && findMergeablePairs().isEmpty
    }

    // MARK: Spawner & Energy Recharge

    /// Spawns a tier-1 (or rare lucky tier-2) item of `category` onto the first empty cell,
    /// deducting `energyCostPerSpawn`. Returns placed position or nil if out of energy / board full.
    @discardableResult
    public mutating func spawnItem(category: ItemCategory) -> BoardPos? {
        guard energy >= config.energyCostPerSpawn else { return nil }
        guard let target = emptyCells.first else { return nil }

        energy -= config.energyCostPerSpawn
        let tier = rng.nextDouble() < config.tier2LuckyChance ? 2 : 1
        setItem(MergeItem(category: category, tier: tier), at: target)
        totalSpawns += 1
        return target
    }

    /// Advances simulation time by `dt`: recharges energy (clamped to `maxEnergy`) and decays combo timer.
    public mutating func step(dt: Double) {
        guard dt > 0 else { return }

        if comboTimer > 0 {
            comboTimer = max(0.0, comboTimer - dt)
            if comboTimer == 0.0 {
                comboCount = 0
            }
        }

        if energy < config.maxEnergy {
            energyRechargeAccumulator += dt
            while energy < config.maxEnergy && energyRechargeAccumulator >= config.energyRechargeSeconds {
                energyRechargeAccumulator -= config.energyRechargeSeconds
                energy += 1
            }
            if energy >= config.maxEnergy {
                energy = config.maxEnergy
                energyRechargeAccumulator = 0.0
            }
        } else {
            energyRechargeAccumulator = 0.0
        }
    }

    // MARK: Customer Orders

    /// Generates a deterministic customer order requesting 1 or 2 items (tiers 2..4) with scaled coin reward.
    public mutating func enqueueRandomOrder() {
        let cats = ItemCategory.allCases
        let count = rng.nextDouble() < 0.45 ? 2 : 1
        var reqs: [MergeItem] = []
        var reward = 0
        for _ in 0..<count {
            let cat = cats[rng.nextInt(upperBound: cats.count)]
            // Tiers 2, 3, or 4 (4 requires 8 tier-1s, 3 requires 4, 2 requires 2)
            let roll = rng.nextInt(upperBound: 10)
            let tier = roll < 4 ? 2 : (roll < 8 ? 3 : 4)
            reqs.append(MergeItem(category: cat, tier: tier))
            reward += (1 << tier) * 5
        }
        let order = CustomerOrder(id: nextOrderID, requirements: reqs, coinReward: reward)
        nextOrderID += 1
        orders.append(order)
    }

    /// Finds distinct board positions matching every item required by `order`, or nil if incomplete.
    public func matchPositions(for order: CustomerOrder) -> [BoardPos]? {
        var used: Set<BoardPos> = []
        var matched: [BoardPos] = []

        for req in order.requirements {
            var found: BoardPos? = nil
            for r in 0..<rows {
                for c in 0..<cols {
                    let pos = BoardPos(c, r)
                    if !used.contains(pos), cells[r * cols + c] == req {
                        found = pos
                        break
                    }
                }
                if found != nil { break }
            }
            guard let f = found else { return nil }
            used.insert(f)
            matched.append(f)
        }
        return matched
    }

    public func canFulfillOrder(at index: Int) -> Bool {
        guard index >= 0 && index < orders.count else { return false }
        return matchPositions(for: orders[index]) != nil
    }

    /// Removes required items from the board, grants coin reward, and removes the fulfilled order.
    @discardableResult
    public mutating func fulfillOrder(at orderIndex: Int) -> Bool {
        guard orderIndex >= 0 && orderIndex < orders.count else { return false }
        let order = orders[orderIndex]
        guard let positions = matchPositions(for: order) else { return false }

        for p in positions {
            setItem(nil, at: p)
        }
        coins += order.coinReward
        ordersCompleted += 1
        orders.remove(at: orderIndex)
        return true
    }

    // MARK: Autonomous Greedy Merge Bot

    /// Runs a deterministic greedy bot until `targetOrders` customer orders are fulfilled (or deadlock / step cap).
    public mutating func runGreedyBot(targetOrders: Int, maxActions: Int = 4000) -> BotSummary {
        while orders.count < 3 {
            enqueueRandomOrder()
        }

        var simTime = 0.0
        var actions = 0

        while ordersCompleted < targetOrders && actions < maxActions {
            actions += 1
            while orders.count < 3 {
                enqueueRandomOrder()
            }

            // 1. Fulfill any ready order immediately
            if let readyIdx = orders.indices.first(where: { canFulfillOrder(at: $0) }) {
                _ = fulfillOrder(at: readyIdx)
                continue
            }

            if isDeadlocked {
                break
            }

            // Focus on the first active order (highest priority)
            let focusOrder = orders[0]

            // Compute still-missing requirements for focusOrder
            var boardInventory: [MergeItem: Int] = [:]
            for cell in cells {
                if let it = cell { boardInventory[it, default: 0] += 1 }
            }
            var missingReqs: [MergeItem] = []
            var tempInv = boardInventory
            for req in focusOrder.requirements {
                if let cnt = tempInv[req], cnt > 0 {
                    tempInv[req] = cnt - 1
                } else {
                    missingReqs.append(req)
                }
            }

            // Determine max needed tier per category across missing requirements
            var neededMaxTier: [ItemCategory: Int] = [:]
            for req in missingReqs {
                neededMaxTier[req.category] = max(neededMaxTier[req.category] ?? 0, req.tier)
            }

            // 2. Pick best mergeable pair:
            //    Priority A: advances a needed category without overshooting its target tier
            //    Priority B: if board has <= 4 empty cells, merge ANY pair to reclaim space
            let pairs = findMergeablePairs()
            let chosenPair: (BoardPos, BoardPos)? = {
                for pair in pairs {
                    if let it = item(at: pair.0), let goalTier = neededMaxTier[it.category], it.tier < goalTier {
                        return pair
                    }
                }
                if emptyCells.count <= 4 {
                    return pairs.first
                }
                return nil
            }()

            if let (src, dst) = chosenPair {
                _ = merge(from: src, to: dst)
                // Brief realistic human merge cadence (0.5s) keeping combo window active
                step(dt: 0.5)
                simTime += 0.5
                continue
            }

            // 3. Otherwise spawn an item for the first missing requirement's category
            if let nextMissing = missingReqs.first, !emptyCells.isEmpty {
                if energy >= config.energyCostPerSpawn {
                    _ = spawnItem(category: nextMissing.category)
                    step(dt: 0.25)
                    simTime += 0.25
                } else {
                    // Wait for energy recharge
                    let wait = config.energyRechargeSeconds
                    step(dt: wait)
                    simTime += wait
                }
                continue
            }

            // 4. Fallback: merge any available pair to break board pressure
            if let fallback = pairs.first {
                _ = merge(from: fallback.0, to: fallback.1)
                step(dt: 0.5)
                simTime += 0.5
            } else {
                break
            }
        }

        return BotSummary(
            ordersCompleted: ordersCompleted,
            totalSpawns: totalSpawns,
            totalMerges: totalMerges,
            maxCombo: maxComboSeen,
            coinsEarned: coins,
            simulatedSeconds: simTime,
            deadlocked: isDeadlocked,
            finalOccupiedCells: occupiedCount
        )
    }
}
