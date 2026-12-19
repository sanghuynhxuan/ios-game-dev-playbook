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

    public mutating func nextDouble() -> Double {
        let bits = nextUInt64() >> 11
        return Double(bits) / Double(1 << 53)
    }
}

// MARK: - Grid & Terrain

public struct GridPos: Hashable, Comparable, Codable {
    public var x: Int
    public var y: Int

    public init(_ x: Int, _ y: Int) {
        self.x = x
        self.y = y
    }

    public func manhattan(to other: GridPos) -> Int {
        abs(x - other.x) + abs(y - other.y)
    }

    public static func < (lhs: GridPos, rhs: GridPos) -> Bool {
        if lhs.y != rhs.y { return lhs.y < rhs.y }
        return lhs.x < rhs.x
    }
}

public enum TileKind: Int, Codable {
    case plain = 0
    case forest = 1
    case halfWall = 2
    case fullWall = 3

    public var moveCost: Int? {
        switch self {
        case .plain: return 1
        case .forest: return 2
        case .halfWall, .fullWall: return nil
        }
    }

    public var blocksLOS: Bool {
        self == .fullWall
    }

    public var coverProvided: CoverLevel {
        switch self {
        case .plain, .forest: return .none
        case .halfWall: return .half
        case .fullWall: return .full
        }
    }
}

public enum CoverLevel: Int, Comparable, Codable {
    case none = 0
    case half = 1
    case full = 2

    public var hitPenalty: Double {
        switch self {
        case .none: return 0.0
        case .half: return 0.25
        case .full: return 0.50
        }
    }

    public static func < (lhs: CoverLevel, rhs: CoverLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

// MARK: - Units & Combat

public enum Team: Int, Codable {
    case blue = 0
    case red = 1

    public var name: String {
        self == .blue ? "blue" : "red"
    }
}

public struct TacticsUnit: Equatable, Codable {
    public var id: Int
    public var name: String
    public var team: Team
    public var pos: GridPos
    public var hp: Int
    public var maxHP: Int
    public var movePoints: Int
    public var attackRange: Int
    public var attackDamage: Int
    public var baseHitChance: Double

    public var isAlive: Bool { hp > 0 }

    public init(
        id: Int,
        name: String,
        team: Team,
        pos: GridPos,
        hp: Int = 100,
        movePoints: Int = 4,
        attackRange: Int = 5,
        attackDamage: Int = 35,
        baseHitChance: Double = 0.85
    ) {
        self.id = id
        self.name = name
        self.team = team
        self.pos = pos
        self.hp = hp
        self.maxHP = hp
        self.movePoints = movePoints
        self.attackRange = attackRange
        self.attackDamage = attackDamage
        self.baseHitChance = baseHitChance
    }
}

public struct AttackPreview: Equatable {
    public let inRange: Bool
    public let hasLOS: Bool
    public let cover: CoverLevel
    public let isFlanked: Bool
    public let hitChance: Double
    public let expectedDamage: Double
    public let isLethal: Bool

    public var canAttack: Bool { inRange && hasLOS }
}

public struct AIWeights {
    public var coverFullBonus: Double = 24.0
    public var coverHalfBonus: Double = 12.0
    public var damageWeight: Double = 1.25
    public var lethalKillBonus: Double = 65.0
    public var threatWeight: Double = 0.85
    public var flankBonus: Double = 10.0
    public var advanceWeight: Double = 2.0

    public init() {}
}

public struct TileEvaluation: Equatable {
    public let tile: GridPos
    public let targetID: Int?
    public let score: Double
    public let coverScore: Double
    public let offenseScore: Double
    public let threatPenalty: Double
}

public struct TurnAction: Equatable, Codable {
    public let turn: Int
    public let actorID: Int
    public let actorTeam: Team
    public let from: GridPos
    public let to: GridPos
    public let targetID: Int?
    public let hitChance: Double
    public let hit: Bool
    public let damage: Int
    public let cover: CoverLevel
    public let flanked: Bool
}

public struct SkirmishResult: Equatable {
    public let winner: Team?
    public let turnsElapsed: Int
    public let actions: [TurnAction]
    public let finalUnits: [TacticsUnit]
}

// MARK: - Tactics Board

public struct TacticsBoard {
    public let width: Int
    public let height: Int
    public var tiles: [TileKind]
    public var units: [TacticsUnit]

    private static let cardinalDirs: [(Int, Int)] = [(1, 0), (-1, 0), (0, 1), (0, -1)]

    public init(width: Int, height: Int, tiles: [TileKind]? = nil, units: [TacticsUnit] = []) {
        self.width = width
        self.height = height
        if let tiles = tiles, tiles.count == width * height {
            self.tiles = tiles
        } else {
            self.tiles = Array(repeating: .plain, count: width * height)
        }
        self.units = units
    }

    public func inBounds(_ p: GridPos) -> Bool {
        p.x >= 0 && p.x < width && p.y >= 0 && p.y < height
    }

    public func tile(at p: GridPos) -> TileKind {
        tiles[p.y * width + p.x]
    }

    public mutating func setTile(_ p: GridPos, _ kind: TileKind) {
        guard inBounds(p) else { return }
        tiles[p.y * width + p.x] = kind
    }

    public func unit(withID id: Int) -> TacticsUnit? {
        units.first { $0.id == id }
    }

    public func livingUnit(at p: GridPos) -> TacticsUnit? {
        units.first { $0.isAlive && $0.pos == p }
    }

    // MARK: Weighted BFS / Dijkstra Movement Range

    /// Returns a map of reachable positions -> minimum movement cost for `unit`.
    /// Terrain costs: plain = 1, forest = 2, walls = blocked.
    /// Enemies block traversal; allies may be traversed but not ended on.
    public func reachableTiles(for unit: TacticsUnit) -> [GridPos: Int] {
        var bestCost: [GridPos: Int] = [unit.pos: 0]
        // Bucketed priority queue (Dial's algorithm) for small integer costs 0...movePoints.
        var buckets = Array(repeating: [GridPos](), count: unit.movePoints + 1)
        buckets[0].append(unit.pos)

        for cost in 0...unit.movePoints {
            var idx = 0
            while idx < buckets[cost].count {
                let cur = buckets[cost][idx]
                idx += 1
                if let known = bestCost[cur], cost > known { continue }

                for (dx, dy) in Self.cardinalDirs {
                    let next = GridPos(cur.x + dx, cur.y + dy)
                    guard inBounds(next), let stepCost = tile(at: next).moveCost else { continue }
                    if let occupant = livingUnit(at: next), occupant.team != unit.team {
                        continue // Enemy blocks passage
                    }
                    let nextCost = cost + stepCost
                    guard nextCost <= unit.movePoints else { continue }
                    if let prev = bestCost[next], prev <= nextCost { continue }
                    bestCost[next] = nextCost
                    buckets[nextCost].append(next)
                }
            }
        }

        // Cannot finish movement on an ally's tile
        var validStops: [GridPos: Int] = [:]
        for (pos, cost) in bestCost {
            if let occupant = livingUnit(at: pos), occupant.id != unit.id {
                continue
            }
            validStops[pos] = cost
        }
        return validStops
    }

    // MARK: Bresenham Line of Sight

    /// Returns all grid cells visited by integer Bresenham line from `a` to `b` (inclusive).
    public func bresenhamLine(from a: GridPos, to b: GridPos) -> [GridPos] {
        var result: [GridPos] = []
        var x0 = a.x
        var y0 = a.y
        let x1 = b.x
        let y1 = b.y
        let dx = abs(x1 - x0)
        let dy = -abs(y1 - y0)
        let sx = x0 < x1 ? 1 : -1
        let sy = y0 < y1 ? 1 : -1
        var err = dx + dy

        while true {
            result.append(GridPos(x0, y0))
            if x0 == x1 && y0 == y1 { break }
            let e2 = 2 * err
            if e2 >= dy {
                err += dy
                x0 += sx
            }
            if e2 <= dx {
                err += dx
                y0 += sy
            }
        }
        return result
    }

    public func hasLineOfSight(from a: GridPos, to b: GridPos) -> Bool {
        guard inBounds(a), inBounds(b) else { return false }
        let line = bresenhamLine(from: a, to: b)
        if line.count <= 2 { return true }
        for i in 1..<(line.count - 1) {
            if tile(at: line[i]).blocksLOS {
                return false
            }
        }
        return true
    }

    // MARK: Directional Cover & Flanking

    /// Checks whether `defenderPos` has any adjacent cover barrier at all.
    public func bestAdjacentCover(at pos: GridPos) -> CoverLevel {
        var best: CoverLevel = .none
        for (dx, dy) in Self.cardinalDirs {
            let n = GridPos(pos.x + dx, pos.y + dy)
            guard inBounds(n) else { continue }
            let c = tile(at: n).coverProvided
            if c > best { best = c }
        }
        return best
    }

    /// Computes directional cover protecting `defenderPos` against an attack from `attackerPos`.
    /// A cardinal barrier adjacent to the defender shields them when it lies strictly on the
    /// attacker's side (positive dot product with defender->attacker vector) and is not the attacker's tile.
    public func directionalCover(attackerPos: GridPos, defenderPos: GridPos) -> CoverLevel {
        let vx = attackerPos.x - defenderPos.x
        let vy = attackerPos.y - defenderPos.y
        if vx == 0 && vy == 0 { return .none }

        var best: CoverLevel = .none
        for (dx, dy) in Self.cardinalDirs {
            let dot = vx * dx + vy * dy
            guard dot > 0 else { continue }
            let barrier = GridPos(defenderPos.x + dx, defenderPos.y + dy)
            guard inBounds(barrier), barrier != attackerPos else { continue }
            let c = tile(at: barrier).coverProvided
            if c > best { best = c }
        }
        return best
    }

    /// Evaluates a prospective shot from `fromPos` by `attacker` against `defender`.
    public func previewAttack(attacker: TacticsUnit, from fromPos: GridPos, target defender: TacticsUnit) -> AttackPreview {
        let dist = fromPos.manhattan(to: defender.pos)
        let inRange = dist > 0 && dist <= attacker.attackRange
        let los = inRange && hasLineOfSight(from: fromPos, to: defender.pos)
        guard inRange && los else {
            return AttackPreview(
                inRange: inRange,
                hasLOS: los,
                cover: .none,
                isFlanked: false,
                hitChance: 0.0,
                expectedDamage: 0.0,
                isLethal: false
            )
        }
        let cover = directionalCover(attackerPos: fromPos, defenderPos: defender.pos)
        let defenderNormallyCovered = bestAdjacentCover(at: defender.pos) != .none
        let isFlanked = defenderNormallyCovered && (cover == .none)
        let rawHit = attacker.baseHitChance - cover.hitPenalty
        let clampedHit = min(0.98, max(0.05, rawHit))
        let expDmg = clampedHit * Double(attacker.attackDamage)
        let isLethal = attacker.attackDamage >= defender.hp
        return AttackPreview(
            inRange: true,
            hasLOS: true,
            cover: cover,
            isFlanked: isFlanked,
            hitChance: clampedHit,
            expectedDamage: expDmg,
            isLethal: isLethal
        )
    }

    // MARK: Tactical AI Tile Scorer

    /// Scores every reachable tile for `unit` and returns the sorted list (highest score first).
    public func evaluateTiles(for unit: TacticsUnit, weights: AIWeights = AIWeights()) -> [TileEvaluation] {
        let reachable = reachableTiles(for: unit)
        let enemies = units.filter { $0.isAlive && $0.team != unit.team }
        let sortedTiles = reachable.keys.sorted()

        var results: [TileEvaluation] = []
        results.reserveCapacity(sortedTiles.count)

        for tilePos in sortedTiles {
            // 1. Defensive cover relative to living enemies
            var coverScore = 0.0
            if !enemies.isEmpty {
                var sumCover = 0.0
                for enemy in enemies {
                    let c = directionalCover(attackerPos: enemy.pos, defenderPos: tilePos)
                    switch c {
                    case .none: break
                    case .half: sumCover += weights.coverHalfBonus
                    case .full: sumCover += weights.coverFullBonus
                    }
                }
                coverScore = sumCover / Double(enemies.count)
            }

            // 2. Best offensive option from this tile
            var bestTargetID: Int? = nil
            var bestOffense = 0.0
            var lethalTargetID: Int? = nil

            for enemy in enemies.sorted(by: { $0.id < $1.id }) {
                let preview = previewAttack(attacker: unit, from: tilePos, target: enemy)
                guard preview.canAttack else { continue }
                var offense = preview.expectedDamage * weights.damageWeight
                if preview.isLethal {
                    offense += weights.lethalKillBonus * preview.hitChance
                }
                if preview.isFlanked {
                    offense += weights.flankBonus
                }
                if offense > bestOffense + 1e-9 || (abs(offense - bestOffense) <= 1e-9 && (bestTargetID == nil || enemy.id < bestTargetID!)) {
                    bestOffense = offense
                    bestTargetID = enemy.id
                    lethalTargetID = preview.isLethal ? enemy.id : nil
                }
            }

            // 3. Threat exposure from surviving enemies (excluding a guaranteed-high-probability lethal target slightly)
            var threatPenalty = 0.0
            for enemy in enemies {
                // Skip threat only if this tile already kills that enemy with high confidence? Keep full threat
                // minus small kill-discount so cover still matters on lethal shots.
                let dist = enemy.pos.manhattan(to: tilePos)
                let effectiveRange = enemy.attackRange + enemy.movePoints
                if dist <= enemy.attackRange && hasLineOfSight(from: enemy.pos, to: tilePos) {
                    let coverVsEnemy = directionalCover(attackerPos: enemy.pos, defenderPos: tilePos)
                    let enemyHit = min(0.98, max(0.05, enemy.baseHitChance - coverVsEnemy.hitPenalty))
                    var expectedThreat = enemyHit * Double(enemy.attackDamage) * weights.threatWeight
                    if enemy.id == lethalTargetID {
                        expectedThreat *= 0.5
                    }
                    threatPenalty += expectedThreat
                } else if dist <= effectiveRange {
                    // Partial future threat if enemy can step into range next turn
                    let coverVsEnemy = directionalCover(attackerPos: enemy.pos, defenderPos: tilePos)
                    let enemyHit = min(0.98, max(0.05, enemy.baseHitChance - coverVsEnemy.hitPenalty))
                    threatPenalty += enemyHit * Double(enemy.attackDamage) * weights.threatWeight * 0.25
                }
            }

            // 4. Advance pull when no direct shot is available
            var advanceScore = 0.0
            if bestTargetID == nil, let nearestDist = enemies.map({ $0.pos.manhattan(to: tilePos) }).min() {
                advanceScore = -Double(nearestDist) * weights.advanceWeight
            }

            let totalScore = coverScore + bestOffense - threatPenalty + advanceScore
            results.append(TileEvaluation(
                tile: tilePos,
                targetID: bestTargetID,
                score: totalScore,
                coverScore: coverScore,
                offenseScore: bestOffense,
                threatPenalty: threatPenalty
            ))
        }

        // Deterministic sort: highest score, then tie-break by tile order
        results.sort { a, b in
            if abs(a.score - b.score) > 1e-9 { return a.score > b.score }
            return a.tile < b.tile
        }
        return results
    }

    // MARK: Deterministic Skirmish Simulation

    public mutating func runSkirmish(seed: UInt64, maxTurns: Int = 40, weights: AIWeights = AIWeights()) -> SkirmishResult {
        var rng = SplitMix64(seed: seed)
        var actions: [TurnAction] = []
        var turn = 0

        while turn < maxTurns {
            let blueAlive = units.contains { $0.isAlive && $0.team == .blue }
            let redAlive = units.contains { $0.isAlive && $0.team == .red }
            if !blueAlive || !redAlive { break }
            turn += 1

            // Alternate unit order deterministically: blue units then red units by id
            let order = units.filter { $0.isAlive }.sorted { a, b in
                if a.team.rawValue != b.team.rawValue { return a.team.rawValue < b.team.rawValue }
                return a.id < b.id
            }.map { $0.id }

            for actorID in order {
                guard let actorIdx = units.firstIndex(where: { $0.id == actorID && $0.isAlive }) else { continue }
                let actor = units[actorIdx]
                let enemiesAlive = units.contains { $0.isAlive && $0.team != actor.team }
                if !enemiesAlive { break }

                let evals = evaluateTiles(for: actor, weights: weights)
                guard let best = evals.first else { continue }

                let fromPos = actor.pos
                units[actorIdx].pos = best.tile

                if let targetID = best.targetID,
                   let targetIdx = units.firstIndex(where: { $0.id == targetID && $0.isAlive }) {
                    let movedActor = units[actorIdx]
                    let target = units[targetIdx]
                    let preview = previewAttack(attacker: movedActor, from: movedActor.pos, target: target)
                    let roll = rng.nextDouble()
                    let didHit = preview.canAttack && roll < preview.hitChance
                    let dmg = didHit ? movedActor.attackDamage : 0
                    if didHit {
                        units[targetIdx].hp = max(0, units[targetIdx].hp - dmg)
                    }
                    actions.append(TurnAction(
                        turn: turn,
                        actorID: movedActor.id,
                        actorTeam: movedActor.team,
                        from: fromPos,
                        to: movedActor.pos,
                        targetID: target.id,
                        hitChance: preview.hitChance,
                        hit: didHit,
                        damage: dmg,
                        cover: preview.cover,
                        flanked: preview.isFlanked
                    ))
                } else {
                    actions.append(TurnAction(
                        turn: turn,
                        actorID: actor.id,
                        actorTeam: actor.team,
                        from: fromPos,
                        to: best.tile,
                        targetID: nil,
                        hitChance: 0.0,
                        hit: false,
                        damage: 0,
                        cover: .none,
                        flanked: false
                    ))
                }
            }
        }

        let blueLeft = units.contains { $0.isAlive && $0.team == .blue }
        let redLeft = units.contains { $0.isAlive && $0.team == .red }
        let winner: Team? = (blueLeft && !redLeft) ? .blue : ((redLeft && !blueLeft) ? .red : nil)
        return SkirmishResult(winner: winner, turnsElapsed: turn, actions: actions, finalUnits: units)
    }

    // MARK: Standard Demo Scenario

    public static func makeDemoBoard() -> TacticsBoard {
        // 10x8 tactical courtyard with central ruin pillars (fullWall), sandbag barriers (halfWall),
        // and wooded flanks (forest, cost 2).
        let w = 10
        let h = 8
        var board = TacticsBoard(width: w, height: h)

        // Central high walls (LOS blockers + full cover)
        for p in [GridPos(4, 2), GridPos(4, 3), GridPos(5, 4), GridPos(5, 5)] {
            board.setTile(p, .fullWall)
        }
        // Low barriers (half cover, shootable over)
        for p in [GridPos(3, 5), GridPos(6, 2), GridPos(2, 3), GridPos(7, 4)] {
            board.setTile(p, .halfWall)
        }
        // Forest patches (2 MP cost)
        for p in [GridPos(1, 1), GridPos(2, 1), GridPos(1, 2), GridPos(7, 6), GridPos(8, 6), GridPos(8, 5), GridPos(5, 1), GridPos(4, 6)] {
            board.setTile(p, .forest)
        }

        board.units = [
            TacticsUnit(id: 1, name: "B1", team: .blue, pos: GridPos(1, 4), hp: 100, movePoints: 4, attackRange: 5, attackDamage: 38, baseHitChance: 0.85),
            TacticsUnit(id: 2, name: "B2", team: .blue, pos: GridPos(2, 6), hp: 100, movePoints: 4, attackRange: 5, attackDamage: 35, baseHitChance: 0.85),
            TacticsUnit(id: 3, name: "R1", team: .red,  pos: GridPos(7, 2), hp: 100, movePoints: 4, attackRange: 5, attackDamage: 38, baseHitChance: 0.85),
            TacticsUnit(id: 4, name: "R2", team: .red,  pos: GridPos(8, 4), hp: 100, movePoints: 4, attackRange: 5, attackDamage: 35, baseHitChance: 0.85),
        ]
        return board
    }
}
