import Foundation

public struct GridPoint: Hashable, Equatable, Comparable {
    public let x: Int
    public let y: Int

    public init(_ x: Int, _ y: Int) {
        self.x = x
        self.y = y
    }

    public static func < (lhs: GridPoint, rhs: GridPoint) -> Bool {
        lhs.y != rhs.y ? lhs.y < rhs.y : lhs.x < rhs.x
    }
}

public enum Rotation: Int, CaseIterable {
    case deg0 = 0
    case deg90 = 1
    case deg180 = 2
    case deg270 = 3
}

public enum BuildingTag: String, Hashable {
    case powerSource
    case conduit
    case powerConsumer
    case farm
    case granary
    case water
    case house
    case workshop
}

public struct SynergyRule: Equatable {
    public let targetTag: BuildingTag
    public let bonusPerNeighbor: Int

    public init(targetTag: BuildingTag, bonusPerNeighbor: Int) {
        self.targetTag = targetTag
        self.bonusPerNeighbor = bonusPerNeighbor
    }
}

public struct BuildingDef {
    public let id: String
    public let name: String
    public let localCells: [GridPoint]
    public let cost: Int
    public let tags: Set<BuildingTag>
    public let synergyRules: [SynergyRule]
    public let generatesPower: Bool
    public let conductsPower: Bool
    public let requiresPower: Bool

    public init(
        id: String,
        name: String,
        localCells: [GridPoint],
        cost: Int,
        tags: Set<BuildingTag>,
        synergyRules: [SynergyRule] = [],
        generatesPower: Bool = false,
        conductsPower: Bool = false,
        requiresPower: Bool = false
    ) {
        self.id = id
        self.name = name
        self.localCells = localCells
        self.cost = max(0, cost)
        self.tags = tags
        self.synergyRules = synergyRules
        self.generatesPower = generatesPower
        self.conductsPower = conductsPower
        self.requiresPower = requiresPower
    }

    public static func rect(width: Int, height: Int) -> [GridPoint] {
        var pts: [GridPoint] = []
        for y in 0..<height {
            for x in 0..<width {
                pts.append(GridPoint(x, y))
            }
        }
        return pts
    }
}

public struct PlacedBuilding: Equatable {
    public let instanceID: Int
    public let defID: String
    public var origin: GridPoint
    public var rotation: Rotation
    public var cells: [GridPoint]
}

public enum PlacementError: Error, Equatable {
    case unknownBuilding
    case outOfBounds
    case collision([Int])
    case insufficientFunds
    case unknownInstance
}

public enum PlaceResult: Equatable {
    case ok(Int)
    case failed(PlacementError)
}

public enum GridOpResult: Equatable {
    case ok
    case failed(PlacementError)
}

public struct GridWorld {
    public let width: Int
    public let height: Int
    public private(set) var occupancy: [Int]
    public private(set) var terrainTags: [Set<BuildingTag>]
    public private(set) var catalog: [String: BuildingDef]
    public private(set) var buildings: [Int: PlacedBuilding] = [:]
    public var treasury: Int
    public let refundRate: Double
    public private(set) var poweredCells: Set<GridPoint> = []
    public private(set) var poweredBuildingIDs: Set<Int> = []
    private var nextInstanceID: Int = 1

    public init(
        width: Int,
        height: Int,
        treasury: Int = 1000,
        refundRate: Double = 0.75,
        definitions: [BuildingDef]
    ) {
        self.width = max(1, width)
        self.height = max(1, height)
        self.occupancy = Array(repeating: 0, count: self.width * self.height)
        self.terrainTags = Array(repeating: [], count: self.width * self.height)
        self.treasury = treasury
        self.refundRate = min(1.0, max(0.0, refundRate))
        var map: [String: BuildingDef] = [:]
        for d in definitions { map[d.id] = d }
        self.catalog = map
    }

    @inline(__always)
    public func inBounds(_ p: GridPoint) -> Bool {
        p.x >= 0 && p.x < width && p.y >= 0 && p.y < height
    }

    @inline(__always)
    private func index(_ p: GridPoint) -> Int {
        p.y * width + p.x
    }

    public mutating func setTerrainTag(_ tag: BuildingTag, at p: GridPoint) {
        guard inBounds(p) else { return }
        terrainTags[index(p)].insert(tag)
    }

    /// Rotates arbitrary cell footprint clockwise by 0/90/180/270 deg and normalizes top-left to (0, 0).
    public static func rotatedCells(_ cells: [GridPoint], rotation: Rotation) -> [GridPoint] {
        guard !cells.isEmpty else { return [] }
        let raw: [GridPoint] = cells.map { p in
            switch rotation {
            case .deg0:   return GridPoint(p.x, p.y)
            case .deg90:  return GridPoint(-p.y, p.x)
            case .deg180: return GridPoint(-p.x, -p.y)
            case .deg270: return GridPoint(p.y, -p.x)
            }
        }
        let minX = raw.map { $0.x }.min() ?? 0
        let minY = raw.map { $0.y }.min() ?? 0
        return raw.map { GridPoint($0.x - minX, $0.y - minY) }.sorted()
    }

    public func worldCells(defID: String, origin: GridPoint, rotation: Rotation) -> [GridPoint]? {
        guard let def = catalog[defID] else { return nil }
        return Self.rotatedCells(def.localCells, rotation: rotation).map {
            GridPoint(origin.x + $0.x, origin.y + $0.y)
        }
    }

    public func validatePlacement(
        defID: String,
        origin: GridPoint,
        rotation: Rotation,
        ignoringInstanceID: Int? = nil
    ) -> Result<[GridPoint], PlacementError> {
        guard let cells = worldCells(defID: defID, origin: origin, rotation: rotation) else {
            return .failure(.unknownBuilding)
        }
        var blocking: Set<Int> = []
        for p in cells {
            if !inBounds(p) {
                return .failure(.outOfBounds)
            }
            // Cannot build on water tiles.
            if terrainTags[index(p)].contains(.water) {
                return .failure(.outOfBounds)
            }
            let occ = occupancy[index(p)]
            if occ != 0 && occ != ignoringInstanceID {
                blocking.insert(occ)
            }
        }
        if !blocking.isEmpty {
            return .failure(.collision(blocking.sorted()))
        }
        return .success(cells)
    }

    @discardableResult
    public mutating func place(defID: String, origin: GridPoint, rotation: Rotation = .deg0) -> PlaceResult {
        guard let def = catalog[defID] else { return .failed(.unknownBuilding) }
        if treasury < def.cost {
            return .failed(.insufficientFunds)
        }
        let cells: [GridPoint]
        switch validatePlacement(defID: defID, origin: origin, rotation: rotation) {
        case .success(let c): cells = c
        case .failure(let err): return .failed(err)
        }

        let id = nextInstanceID
        nextInstanceID += 1
        treasury -= def.cost
        for p in cells {
            occupancy[index(p)] = id
        }
        buildings[id] = PlacedBuilding(instanceID: id, defID: defID, origin: origin, rotation: rotation, cells: cells)
        recomputePowerNetwork()
        return .ok(id)
    }

    /// Demolishes a building, clears all its footprint cells, refunds `floor(cost * refundRate)`,
    /// and updates the utility power network immediately.
    @discardableResult
    public mutating func demolish(instanceID: Int) -> Int? {
        guard let b = buildings.removeValue(forKey: instanceID),
              let def = catalog[b.defID] else {
            return nil
        }
        for p in b.cells {
            if occupancy[index(p)] == instanceID {
                occupancy[index(p)] = 0
            }
        }
        let refund = Int(floor(Double(def.cost) * refundRate))
        treasury += refund
        recomputePowerNetwork()
        return refund
    }

    /// Atomic move: allows the new footprint to overlap the building's own old footprint.
    /// Mutates nothing if the destination is out of bounds or collides with another building.
    @discardableResult
    public mutating func move(instanceID: Int, to newOrigin: GridPoint, rotation newRotation: Rotation) -> GridOpResult {
        guard let existing = buildings[instanceID] else { return .failed(.unknownInstance) }
        let newCells: [GridPoint]
        switch validatePlacement(defID: existing.defID, origin: newOrigin, rotation: newRotation, ignoringInstanceID: instanceID) {
        case .success(let c): newCells = c
        case .failure(let err): return .failed(err)
        }

        for p in existing.cells {
            occupancy[index(p)] = 0
        }
        for p in newCells {
            occupancy[index(p)] = instanceID
        }
        buildings[instanceID] = PlacedBuilding(
            instanceID: instanceID,
            defID: existing.defID,
            origin: newOrigin,
            rotation: newRotation,
            cells: newCells
        )
        recomputePowerNetwork()
        return .ok
    }

    /// Computes orthogonal adjacency synergy bonus.
    /// Counts each distinct adjacent building matching a rule's tag once, and each adjacent matching terrain tile once.
    public func adjacencySynergyScore(instanceID: Int) -> Int {
        guard let b = buildings[instanceID], let def = catalog[b.defID], !def.synergyRules.isEmpty else {
            return 0
        }
        let ownSet = Set(b.cells)
        let dirs = [GridPoint(1, 0), GridPoint(-1, 0), GridPoint(0, 1), GridPoint(0, -1)]
        var neighborBuildingIDs: Set<Int> = []
        var neighborTerrainCells: Set<GridPoint> = []

        for cell in b.cells {
            for d in dirs {
                let np = GridPoint(cell.x + d.x, cell.y + d.y)
                guard inBounds(np), !ownSet.contains(np) else { continue }
                let occ = occupancy[index(np)]
                if occ != 0 && occ != instanceID {
                    neighborBuildingIDs.insert(occ)
                }
                if !terrainTags[index(np)].isEmpty {
                    neighborTerrainCells.insert(np)
                }
            }
        }

        var score = 0
        for rule in def.synergyRules {
            var matches = 0
            for nbID in neighborBuildingIDs {
                if let nb = buildings[nbID], let nbDef = catalog[nb.defID], nbDef.tags.contains(rule.targetTag) {
                    matches += 1
                }
            }
            for tp in neighborTerrainCells {
                if terrainTags[index(tp)].contains(rule.targetTag) {
                    matches += 1
                }
            }
            score += matches * rule.bonusPerNeighbor
        }
        return score
    }

    /// Multi-source BFS power propagation from all power sources through conduits to power consumers.
    public mutating func recomputePowerNetwork() {
        poweredCells.removeAll(keepingCapacity: true)
        poweredBuildingIDs.removeAll(keepingCapacity: true)

        var queue: [GridPoint] = []
        var head = 0

        // Seed BFS with every cell belonging to a power source.
        for id in buildings.keys.sorted() {
            guard let b = buildings[id], let def = catalog[b.defID], def.generatesPower else { continue }
            poweredBuildingIDs.insert(id)
            for p in b.cells {
                if poweredCells.insert(p).inserted {
                    queue.append(p)
                }
            }
        }

        let dirs = [GridPoint(1, 0), GridPoint(-1, 0), GridPoint(0, 1), GridPoint(0, -1)]
        while head < queue.count {
            let cur = queue[head]
            head += 1

            for d in dirs {
                let np = GridPoint(cur.x + d.x, cur.y + d.y)
                guard inBounds(np) else { continue }
                let occ = occupancy[index(np)]
                guard occ != 0, let nb = buildings[occ], let nbDef = catalog[nb.defID] else { continue }

                if nbDef.requiresPower || nbDef.conductsPower || nbDef.generatesPower {
                    poweredBuildingIDs.insert(occ)
                }

                // Only power sources and conduits propagate power further along the graph.
                if nbDef.conductsPower || nbDef.generatesPower {
                    for cell in nb.cells {
                        if poweredCells.insert(cell).inserted {
                            queue.append(cell)
                        }
                    }
                }
            }
        }
    }

    public func isPowered(instanceID: Int) -> Bool {
        poweredBuildingIDs.contains(instanceID)
    }

    public func stateHash() -> UInt64 {
        var h: UInt64 = 14695981039346656037
        func mix(_ v: UInt64) {
            h ^= v
            h = h &* 1099511628211
        }
        mix(UInt64(bitPattern: Int64(treasury)))
        for occ in occupancy {
            mix(UInt64(bitPattern: Int64(occ)))
        }
        for id in poweredBuildingIDs.sorted() {
            mix(UInt64(id) ^ 0xA5A5)
        }
        return h
    }
}
