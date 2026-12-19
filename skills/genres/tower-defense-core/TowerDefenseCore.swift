import Foundation

public struct GridPos: Hashable, Equatable {
    public let x: Int
    public let y: Int

    public init(_ x: Int, _ y: Int) {
        self.x = x
        self.y = y
    }
}

public enum TargetingPolicy: String, CaseIterable, Equatable {
    case first      // closest to exit along path
    case last       // farthest from exit along path
    case strongest  // highest current HP
    case closest    // smallest Euclidean distance to tower
}

public struct TowerStats {
    public let level: Int
    public let upgradeCost: Int
    public let damage: Double
    public let fireRate: Double   // shots per second
    public let range: Double      // in grid tiles

    public var dps: Double { damage * fireRate }

    public static func forLevel(_ level: Int) -> TowerStats {
        switch level {
        case 1:
            return TowerStats(level: 1, upgradeCost: 50, damage: 18.0, fireRate: 1.20, range: 2.6)
        case 2:
            return TowerStats(level: 2, upgradeCost: 45, damage: 34.0, fireRate: 1.45, range: 3.0)
        default:
            return TowerStats(level: 3, upgradeCost: 70, damage: 58.0, fireRate: 1.70, range: 3.4)
        }
    }
}

public struct Tower {
    public let id: Int
    public let pos: GridPos
    public var level: Int = 1
    public var policy: TargetingPolicy = .first
    public var cooldown: Double = 0.0
    public var totalInvestedGold: Int = 50
    public var totalDamageDealt: Double = 0.0

    public var stats: TowerStats { TowerStats.forLevel(level) }
    public var nextUpgradeCost: Int? { level < 3 ? TowerStats.forLevel(level + 1).upgradeCost : nil }
}

public struct EnemyUnit {
    public let id: Int
    public var x: Double
    public var y: Double
    public var hp: Double
    public let maxHp: Double
    public let speed: Double          // tiles per second
    public let bounty: Int
    public var path: [GridPos]
    public var pathIndex: Int = 0
    public var alive: Bool = true
    public var leaked: Bool = false

    public var remainingPathDistance: Double {
        guard pathIndex < path.count else { return 0.0 }
        let target = path[pathIndex]
        let dx = Double(target.x) + 0.5 - x
        let dy = Double(target.y) + 0.5 - y
        var dist = (dx * dx + dy * dy).squareRoot()
        if pathIndex + 1 < path.count {
            dist += Double(path.count - 1 - pathIndex)
        }
        return dist
    }
}

public struct Projectile {
    public let towerId: Int
    public let targetEnemyId: Int
    public var x: Double
    public var y: Double
    public let speed: Double
    public let damage: Double
    public var active: Bool = true
}

public struct WaveSpec {
    public let waveNumber: Int
    public let enemyCount: Int
    public let enemyHp: Double
    public let enemySpeed: Double
    public let killBounty: Int
    public let spawnInterval: Double
    public let clearBounty: Int

    public var totalWaveHp: Double { Double(enemyCount) * enemyHp }
}

public func makeDefaultWaves(count: Int = 8) -> [WaveSpec] {
    var waves: [WaveSpec] = []
    for w in 1...count {
        let n = 6 + w * 2
        let hp = 42.0 * pow(1.36, Double(w - 1))
        let spd = 1.65 + Double(w - 1) * 0.12
        let killGold = 10 + w
        let clearGold = 30 + w * 10
        let interval = max(0.38, 0.72 - Double(w - 1) * 0.04)
        waves.append(WaveSpec(
            waveNumber: w,
            enemyCount: n,
            enemyHp: hp.rounded(),
            enemySpeed: spd,
            killBounty: killGold,
            spawnInterval: interval,
            clearBounty: clearGold
        ))
    }
    return waves
}

public struct WaveReport {
    public let waveNumber: Int
    public let totalWaveHp: Double
    public let totalTowerDps: Double
    public let livesRemaining: Int
    public let goldAfter: Int
    public let towerCount: Int
    public let pathLength: Int
}

public struct TowerDefenseGame {
    public let width: Int
    public let height: Int
    public let spawn: GridPos
    public let exit: GridPos
    public var walls: Set<GridPos>
    public var towers: [Tower] = []
    public var enemies: [EnemyUnit] = []
    public var projectiles: [Projectile] = []
    public var currentPath: [GridPos] = []

    public var gold: Int = 120
    public var lives: Int = 20
    public var elapsedTime: Double = 0.0
    public var totalKills: Int = 0
    public var totalLeaks: Int = 0

    private var nextTowerId: Int = 1
    private var nextEnemyId: Int = 1

    public init(width: Int = 14, height: Int = 9, spawn: GridPos = GridPos(0, 4), exit: GridPos = GridPos(13, 4), walls: Set<GridPos> = []) {
        self.width = width
        self.height = height
        self.spawn = spawn
        self.exit = exit
        self.walls = walls
        self.currentPath = findPath(from: spawn, to: exit, extraBlocked: nil) ?? []
    }

    public static func makeShowcaseMap() -> TowerDefenseGame {
        // Two staggered rock baffles create an open central field ready for player mazing
        let rocks: Set<GridPos> = [
            GridPos(4, 1), GridPos(4, 2), GridPos(4, 3),
            GridPos(9, 5), GridPos(9, 6), GridPos(9, 7),
        ]
        return TowerDefenseGame(width: 14, height: 9, spawn: GridPos(0, 4), exit: GridPos(13, 4), walls: rocks)
    }

    public func isInside(_ pos: GridPos) -> Bool {
        return pos.x >= 0 && pos.x < width && pos.y >= 0 && pos.y < height
    }

    public func towerAt(_ pos: GridPos) -> Tower? {
        return towers.first { $0.pos == pos }
    }

    public func isBlocked(_ pos: GridPos, extraBlocked: GridPos? = nil) -> Bool {
        if !isInside(pos) { return true }
        if extraBlocked == pos { return true }
        if walls.contains(pos) { return true }
        if towers.contains(where: { $0.pos == pos }) { return true }
        return false
    }

    /// Breadth-first search shortest path on the 4-connected grid.
    public func findPath(from start: GridPos, to goal: GridPos, extraBlocked: GridPos? = nil) -> [GridPos]? {
        guard isInside(start), isInside(goal) else { return nil }
        if isBlocked(start, extraBlocked: extraBlocked) || isBlocked(goal, extraBlocked: extraBlocked) {
            return nil
        }

        let total = width * height
        var visited = Array(repeating: false, count: total)
        var parent = Array(repeating: -1, count: total)
        var queue = [Int]()
        queue.reserveCapacity(total)

        let startIdx = start.y * width + start.x
        let goalIdx = goal.y * width + goal.x
        visited[startIdx] = true
        queue.append(startIdx)

        let dirs = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        var head = 0
        var found = false

        while head < queue.count {
            let cur = queue[head]
            head += 1
            if cur == goalIdx {
                found = true
                break
            }
            let cx = cur % width
            let cy = cur / width
            for (dx, dy) in dirs {
                let nx = cx + dx
                let ny = cy + dy
                if nx < 0 || nx >= width || ny < 0 || ny >= height { continue }
                let nIdx = ny * width + nx
                if visited[nIdx] { continue }
                let gp = GridPos(nx, ny)
                if isBlocked(gp, extraBlocked: extraBlocked) { continue }
                visited[nIdx] = true
                parent[nIdx] = cur
                queue.append(nIdx)
            }
        }

        guard found else { return nil }
        var rev: [GridPos] = []
        var cur = goalIdx
        while cur != -1 {
            rev.append(GridPos(cur % width, cur / width))
            cur = parent[cur]
        }
        return rev.reversed()
    }

    public func canPlaceTower(at pos: GridPos) -> Bool {
        guard isInside(pos), pos != spawn, pos != exit else { return false }
        guard !isBlocked(pos) else { return false }
        // Reject if an active enemy currently stands on this cell
        for e in enemies where e.alive {
            if Int(floor(e.x)) == pos.x && Int(floor(e.y)) == pos.y {
                return false
            }
        }
        // Reject if blocking this cell seals off spawn -> exit
        guard findPath(from: spawn, to: exit, extraBlocked: pos) != nil else {
            return false
        }
        // Reject if any active enemy would be trapped with no route to exit
        for e in enemies where e.alive {
            let eCell = GridPos(max(0, min(width - 1, Int(floor(e.x)))), max(0, min(height - 1, Int(floor(e.y)))))
            if findPath(from: eCell, to: exit, extraBlocked: pos) == nil {
                return false
            }
        }
        return true
    }

    @discardableResult
    public mutating func placeTower(at pos: GridPos, policy: TargetingPolicy = .first) -> Bool {
        let baseCost = TowerStats.forLevel(1).upgradeCost
        guard gold >= baseCost, canPlaceTower(at: pos) else { return false }
        guard let newPath = findPath(from: spawn, to: exit, extraBlocked: pos) else { return false }

        gold -= baseCost
        let t = Tower(id: nextTowerId, pos: pos, level: 1, policy: policy, cooldown: 0.0, totalInvestedGold: baseCost)
        nextTowerId += 1
        towers.append(t)
        currentPath = newPath

        // Dynamically reroute any active enemies
        for i in enemies.indices where enemies[i].alive {
            let eCell = GridPos(
                max(0, min(width - 1, Int(floor(enemies[i].x)))),
                max(0, min(height - 1, Int(floor(enemies[i].y))))
            )
            if let rerouted = findPath(from: eCell, to: exit) {
                enemies[i].path = rerouted
                enemies[i].pathIndex = min(1, max(0, rerouted.count - 1))
            }
        }
        return true
    }

    @discardableResult
    public mutating func upgradeTower(id: Int) -> Bool {
        guard let idx = towers.firstIndex(where: { $0.id == id }) else { return false }
        guard let cost = towers[idx].nextUpgradeCost, gold >= cost else { return false }
        gold -= cost
        towers[idx].level += 1
        towers[idx].totalInvestedGold += cost
        return true
    }

    public var totalTowerDps: Double {
        towers.reduce(0.0) { $0 + $1.stats.dps }
    }

    public func selectTarget(for tower: Tower) -> EnemyUnit? {
        let tx = Double(tower.pos.x) + 0.5
        let ty = Double(tower.pos.y) + 0.5
        let r2 = tower.stats.range * tower.stats.range

        var inRange: [(EnemyUnit, Double)] = []
        for e in enemies where e.alive {
            let dx = e.x - tx
            let dy = e.y - ty
            let d2 = dx * dx + dy * dy
            if d2 <= r2 {
                inRange.append((e, d2))
            }
        }
        guard !inRange.isEmpty else { return nil }

        switch tower.policy {
        case .first:
            return inRange.min {
                if abs($0.0.remainingPathDistance - $1.0.remainingPathDistance) > 1e-6 {
                    return $0.0.remainingPathDistance < $1.0.remainingPathDistance
                }
                return $0.0.id < $1.0.id
            }?.0
        case .last:
            return inRange.max {
                if abs($0.0.remainingPathDistance - $1.0.remainingPathDistance) > 1e-6 {
                    return $0.0.remainingPathDistance < $1.0.remainingPathDistance
                }
                return $0.0.id > $1.0.id
            }?.0
        case .strongest:
            return inRange.max {
                if abs($0.0.hp - $1.0.hp) > 1e-6 {
                    return $0.0.hp < $1.0.hp
                }
                return $0.0.remainingPathDistance > $1.0.remainingPathDistance
            }?.0
        case .closest:
            return inRange.min {
                if abs($0.1 - $1.1) > 1e-6 {
                    return $0.1 < $1.1
                }
                return $0.0.id < $1.0.id
            }?.0
        }
    }

    public mutating func spawnEnemy(hp: Double, speed: Double, bounty: Int) {
        let e = EnemyUnit(
            id: nextEnemyId,
            x: Double(spawn.x) + 0.5,
            y: Double(spawn.y) + 0.5,
            hp: hp,
            maxHp: hp,
            speed: speed,
            bounty: bounty,
            path: currentPath,
            pathIndex: min(1, max(0, currentPath.count - 1))
        )
        nextEnemyId += 1
        enemies.append(e)
    }

    public mutating func step(dt: Double) {
        elapsedTime += dt

        // 1. Move enemies along their grid paths
        for i in enemies.indices where enemies[i].alive {
            var remainingMove = enemies[i].speed * dt
            while remainingMove > 0.0 && enemies[i].pathIndex < enemies[i].path.count {
                let wp = enemies[i].path[enemies[i].pathIndex]
                let wx = Double(wp.x) + 0.5
                let wy = Double(wp.y) + 0.5
                let dx = wx - enemies[i].x
                let dy = wy - enemies[i].y
                let dist = (dx * dx + dy * dy).squareRoot()
                if dist <= remainingMove + 1e-9 {
                    enemies[i].x = wx
                    enemies[i].y = wy
                    remainingMove -= dist
                    enemies[i].pathIndex += 1
                } else {
                    enemies[i].x += (dx / dist) * remainingMove
                    enemies[i].y += (dy / dist) * remainingMove
                    remainingMove = 0.0
                }
            }
            if enemies[i].pathIndex >= enemies[i].path.count {
                enemies[i].alive = false
                enemies[i].leaked = true
                lives = max(0, lives - 1)
                totalLeaks += 1
            }
        }

        // 2. Towers acquire targets and fire projectiles
        for i in towers.indices {
            if towers[i].cooldown > 0.0 {
                towers[i].cooldown = max(0.0, towers[i].cooldown - dt)
            }
            if towers[i].cooldown <= 0.0, let target = selectTarget(for: towers[i]) {
                let stats = towers[i].stats
                let p = Projectile(
                    towerId: towers[i].id,
                    targetEnemyId: target.id,
                    x: Double(towers[i].pos.x) + 0.5,
                    y: Double(towers[i].pos.y) + 0.5,
                    speed: 14.0,
                    damage: stats.damage
                )
                projectiles.append(p)
                towers[i].cooldown = 1.0 / stats.fireRate
            }
        }

        // 3. Advance homing projectiles and apply impact damage
        for i in projectiles.indices where projectiles[i].active {
            guard let eIdx = enemies.firstIndex(where: { $0.id == projectiles[i].targetEnemyId && $0.alive }) else {
                projectiles[i].active = false
                continue
            }
            let dx = enemies[eIdx].x - projectiles[i].x
            let dy = enemies[eIdx].y - projectiles[i].y
            let dist = (dx * dx + dy * dy).squareRoot()
            let move = projectiles[i].speed * dt
            if dist <= move + 0.15 {
                let dmg = projectiles[i].damage
                enemies[eIdx].hp -= dmg
                if let tIdx = towers.firstIndex(where: { $0.id == projectiles[i].towerId }) {
                    towers[tIdx].totalDamageDealt += dmg
                }
                if enemies[eIdx].hp <= 0.0 && enemies[eIdx].alive {
                    enemies[eIdx].alive = false
                    gold += enemies[eIdx].bounty
                    totalKills += 1
                }
                projectiles[i].active = false
            } else {
                projectiles[i].x += (dx / dist) * move
                projectiles[i].y += (dy / dist) * move
            }
        }

        projectiles.removeAll { !$0.active }
        enemies.removeAll { !$0.alive }
    }

    public mutating func runWave(_ spec: WaveSpec, dt: Double = 1.0 / 30.0) -> WaveReport {
        var spawned = 0
        var spawnTimer = 0.0
        var safetyTicks = 0

        while (spawned < spec.enemyCount || !enemies.isEmpty) && lives > 0 && safetyTicks < 6000 {
            if spawned < spec.enemyCount {
                spawnTimer -= dt
                if spawnTimer <= 0.0 {
                    spawnEnemy(hp: spec.enemyHp, speed: spec.enemySpeed, bounty: spec.killBounty)
                    spawned += 1
                    spawnTimer += spec.spawnInterval
                }
            }
            step(dt: dt)
            safetyTicks += 1
        }

        if lives > 0 {
            gold += spec.clearBounty
        }
        return WaveReport(
            waveNumber: spec.waveNumber,
            totalWaveHp: spec.totalWaveHp,
            totalTowerDps: totalTowerDps,
            livesRemaining: lives,
            goldAfter: gold,
            towerCount: towers.count,
            pathLength: currentPath.count
        )
    }
}

/// Greedy defense bot that balances path-lengthening mazing, high-coverage placement, and DPS-per-gold upgrades.
public struct GreedyDefenseBot {
    public init() {}

    public func spendGold(on game: inout TowerDefenseGame) {
        let baseCost = TowerStats.forLevel(1).upgradeCost
        var safety = 0
        while safety < 20 {
            safety += 1
            // Option A: best upgrade by marginal DPS per gold
            var bestUpgradeId: Int? = nil
            var bestUpgradeScore = -1.0
            for t in game.towers {
                if let cost = t.nextUpgradeCost, game.gold >= cost {
                    let nextStats = TowerStats.forLevel(t.level + 1)
                    let deltaDps = nextStats.dps - t.stats.dps
                    let cov = coverageCount(at: t.pos, range: nextStats.range, path: game.currentPath)
                    let score = (deltaDps / Double(cost)) * Double(max(1, cov))
                    if score > bestUpgradeScore {
                        bestUpgradeScore = score
                        bestUpgradeId = t.id
                    }
                }
            }

            // Option B: best new tower placement by path coverage + mazing bonus
            var bestPlacePos: GridPos? = nil
            var bestPlaceScore = -1.0
            if game.gold >= baseCost {
                let curLen = game.currentPath.count
                let baseStats = TowerStats.forLevel(1)
                for y in 1..<(game.height - 1) {
                    for x in 1..<(game.width - 1) {
                        let gp = GridPos(x, y)
                        guard game.canPlaceTower(at: gp) else { continue }
                        guard let candPath = game.findPath(from: game.spawn, to: game.exit, extraBlocked: gp) else { continue }
                        let cov = coverageCount(at: gp, range: baseStats.range, path: candPath)
                        let mazeGain = max(0, candPath.count - curLen)
                        let score = (baseStats.dps / Double(baseCost)) * Double(cov) + Double(mazeGain) * 1.6
                        if score > bestPlaceScore {
                            bestPlaceScore = score
                            bestPlacePos = gp
                        }
                    }
                }
            }

            if bestUpgradeId == nil && bestPlacePos == nil {
                break
            }

            // Build at least 3 towers first for broad map coverage, then pick higher score
            let preferBuild = (game.towers.count < 3 && bestPlacePos != nil)
            if preferBuild || bestPlaceScore >= bestUpgradeScore {
                if let pos = bestPlacePos {
                    let policy: TargetingPolicy = (game.towers.count % 3 == 2) ? .strongest : .first
                    if !game.placeTower(at: pos, policy: policy) { break }
                } else {
                    break
                }
            } else if let uid = bestUpgradeId {
                if !game.upgradeTower(id: uid) { break }
            }
        }
    }

    private func coverageCount(at pos: GridPos, range: Double, path: [GridPos]) -> Int {
        let tx = Double(pos.x) + 0.5
        let ty = Double(pos.y) + 0.5
        let r2 = range * range
        var count = 0
        for p in path {
            let dx = Double(p.x) + 0.5 - tx
            let dy = Double(p.y) + 0.5 - ty
            if dx * dx + dy * dy <= r2 {
                count += 1
            }
        }
        return count
    }
}
