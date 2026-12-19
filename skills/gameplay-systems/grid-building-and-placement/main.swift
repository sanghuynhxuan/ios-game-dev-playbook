import Foundation

func makeCityCatalog() -> [BuildingDef] {
    [
        BuildingDef(
            id: "power_plant",
            name: "Power Plant",
            localCells: BuildingDef.rect(width: 2, height: 2),
            cost: 200,
            tags: [.powerSource],
            generatesPower: true,
            conductsPower: true,
            requiresPower: false
        ),
        BuildingDef(
            id: "conduit",
            name: "Conduit",
            localCells: [GridPoint(0, 0)],
            cost: 10,
            tags: [.conduit],
            generatesPower: false,
            conductsPower: true,
            requiresPower: false
        ),
        BuildingDef(
            id: "house",
            name: "House",
            localCells: BuildingDef.rect(width: 2, height: 2),
            cost: 80,
            tags: [.house, .powerConsumer],
            synergyRules: [SynergyRule(targetTag: .farm, bonusPerNeighbor: 5)],
            generatesPower: false,
            conductsPower: false,
            requiresPower: true
        ),
        BuildingDef(
            id: "granary",
            name: "Granary",
            localCells: BuildingDef.rect(width: 2, height: 3),
            cost: 120,
            tags: [.granary, .powerConsumer],
            generatesPower: false,
            conductsPower: false,
            requiresPower: true
        ),
        BuildingDef(
            id: "farm",
            name: "L-Farm",
            localCells: [GridPoint(0, 0), GridPoint(0, 1), GridPoint(0, 2), GridPoint(1, 2)],
            cost: 100,
            tags: [.farm, .powerConsumer],
            synergyRules: [
                SynergyRule(targetTag: .water, bonusPerNeighbor: 10),
                SynergyRule(targetTag: .granary, bonusPerNeighbor: 15)
            ],
            generatesPower: false,
            conductsPower: false,
            requiresPower: true
        ),
        BuildingDef(
            id: "workshop",
            name: "L-Shop",
            localCells: [GridPoint(0, 0), GridPoint(0, 1), GridPoint(0, 2), GridPoint(1, 2)],
            cost: 140,
            tags: [.workshop, .powerConsumer],
            synergyRules: [SynergyRule(targetTag: .house, bonusPerNeighbor: 8)],
            generatesPower: false,
            conductsPower: false,
            requiresPower: true
        )
    ]
}

func buildDemoCity() -> (GridWorld, Int) {
    var w = GridWorld(width: 12, height: 9, treasury: 2000, refundRate: 0.75, definitions: makeCityCatalog())
    // River along column x = 0 (rows 0..8)
    for y in 0..<9 {
        w.setTerrainTag(.water, at: GridPoint(0, y))
    }

    // Power plant top-left next to river
    _ = w.place(defID: "power_plant", origin: GridPoint(1, 1), rotation: .deg0)

    // Conduit spine across row y = 3, with a choke-point bridge at (6, 3)
    _ = w.place(defID: "conduit", origin: GridPoint(1, 3), rotation: .deg0)
    _ = w.place(defID: "conduit", origin: GridPoint(2, 3), rotation: .deg0)
    _ = w.place(defID: "conduit", origin: GridPoint(3, 3), rotation: .deg0)
    _ = w.place(defID: "conduit", origin: GridPoint(4, 3), rotation: .deg0)
    _ = w.place(defID: "conduit", origin: GridPoint(5, 3), rotation: .deg0)
    let chokeRes = w.place(defID: "conduit", origin: GridPoint(6, 3), rotation: .deg0)
    let chokeID: Int
    if case .ok(let id) = chokeRes { chokeID = id } else { chokeID = -1 }
    _ = w.place(defID: "conduit", origin: GridPoint(7, 3), rotation: .deg0)
    _ = w.place(defID: "conduit", origin: GridPoint(8, 3), rotation: .deg0)
    _ = w.place(defID: "conduit", origin: GridPoint(9, 3), rotation: .deg0)
    _ = w.place(defID: "conduit", origin: GridPoint(8, 4), rotation: .deg0)
    _ = w.place(defID: "conduit", origin: GridPoint(8, 5), rotation: .deg0)

    // West side: L-shaped farm touching river (x=1, y=4..6) + interlocking L-workshop (rot 180) + rotated 2x3 granary
    _ = w.place(defID: "farm", origin: GridPoint(1, 4), rotation: .deg0)       // cells (1,4),(1,5),(1,6),(2,6)
    _ = w.place(defID: "workshop", origin: GridPoint(2, 4), rotation: .deg180) // cells (2,4),(3,4),(3,5),(3,6) interlocks!
    _ = w.place(defID: "granary", origin: GridPoint(4, 1), rotation: .deg90)   // 3x2 rotated at (4..6, 1..2)
    _ = w.place(defID: "house", origin: GridPoint(4, 4), rotation: .deg0)      // (4..5, 4..5)

    // East side (downstream of choke conduit (6,3)): two houses + rotated granary
    _ = w.place(defID: "house", origin: GridPoint(8, 1), rotation: .deg0)      // (8..9, 1..2)
    _ = w.place(defID: "house", origin: GridPoint(9, 5), rotation: .deg0)      // (9..10, 5..6)
    _ = w.place(defID: "granary", origin: GridPoint(6, 6), rotation: .deg90)   // (6..8, 6..7)

    return (w, chokeID)
}

func dumpSnapshotJSON(_ w: GridWorld) -> String {
    var bItems: [String] = []
    for id in w.buildings.keys.sorted() {
        guard let b = w.buildings[id], let def = w.catalog[b.defID] else { continue }
        let cellsStr = b.cells.map { "[\($0.x),\($0.y)]" }.joined(separator: ",")
        let powered = w.isPowered(instanceID: id) ? "true" : "false"
        let bonus = w.adjacencySynergyScore(instanceID: id)
        bItems.append("{\"id\":\(id),\"def\":\"\(b.defID)\",\"name\":\"\(def.name)\",\"rot\":\(b.rotation.rawValue * 90),\"powered\":\(powered),\"requiresPower\":\(def.requiresPower ? "true" : "false"),\"bonus\":\(bonus),\"cells\":[\(cellsStr)]}")
    }
    var waterCells: [String] = []
    for y in 0..<w.height {
        for x in 0..<w.width {
            if w.terrainTags[y * w.width + x].contains(.water) {
                waterCells.append("[\(x),\(y)]")
            }
        }
    }
    return "{\"width\":\(w.width),\"height\":\(w.height),\"water\":[\(waterCells.joined(separator: ","))],\"buildings\":[\(bItems.joined(separator: ","))]}"
}

if CommandLine.arguments.contains("--dump") {
    var (city, chokeID) = buildDemoCity()
    let beforeJSON = dumpSnapshotJSON(city)
    _ = city.demolish(instanceID: chokeID)
    let afterJSON = dumpSnapshotJSON(city)
    print("{\"choke\":[6,3],\"before\":\(beforeJSON),\"after\":\(afterJSON)}")
    exit(0)
}

var passed = 0
var failed = 0

func check(_ cond: Bool, _ msg: String) {
    if cond {
        passed += 1
    } else {
        failed += 1
        print("FAIL: \(msg)")
    }
}

// 1. 2x3 footprint rotates cleanly 0/90/180/270 deg with exact cell coordinates
do {
    let base = BuildingDef.rect(width: 2, height: 3)
    let r0 = GridWorld.rotatedCells(base, rotation: .deg0)
    let r90 = GridWorld.rotatedCells(base, rotation: .deg90)
    let r180 = GridWorld.rotatedCells(base, rotation: .deg180)
    let r270 = GridWorld.rotatedCells(base, rotation: .deg270)
    let expected3x2 = BuildingDef.rect(width: 3, height: 2).sorted()
    check(
        r0 == base.sorted() && r90 == expected3x2 && r180 == base.sorted() && r270 == expected3x2,
        "2x3 footprint rotates cleanly between 2x3 and 3x2 across 0/90/180/270 deg"
    )
}

// 2. Out-of-bounds placement is rejected without mutating treasury or grid
do {
    var w = GridWorld(width: 6, height: 6, treasury: 500, definitions: makeCityCatalog())
    let hashBefore = w.stateHash()
    let res = w.place(defID: "granary", origin: GridPoint(5, 4), rotation: .deg0)
    check(
        res == .failed(.outOfBounds) && w.stateHash() == hashBefore && w.treasury == 500,
        "out-of-bounds placement fails cleanly without mutating grid or treasury"
    )
}

// 3. Overlapping placement is rejected with blocking building ID
do {
    var w = GridWorld(width: 8, height: 8, treasury: 500, definitions: makeCityCatalog())
    let p1 = w.place(defID: "house", origin: GridPoint(2, 2), rotation: .deg0)
    let p2 = w.place(defID: "house", origin: GridPoint(3, 3), rotation: .deg0)
    check(
        p1 == .ok(1) && p2 == .failed(.collision([1])) && w.buildings.count == 1,
        "overlapping placement fails cleanly and reports blocking instanceID [1]"
    )
}

// 4. L-shaped buildings allow valid interlocking placement inside the empty notch
do {
    var w = GridWorld(width: 8, height: 8, treasury: 500, definitions: makeCityCatalog())
    let r1 = w.place(defID: "farm", origin: GridPoint(1, 1), rotation: .deg0)       // (1,1),(1,2),(1,3),(2,3)
    let r2 = w.place(defID: "workshop", origin: GridPoint(2, 1), rotation: .deg180) // (2,1),(3,1),(3,2),(3,3)
    let occupiedCells = w.occupancy.filter { $0 != 0 }.count
    check(
        r1 == .ok(1) && r2 == .ok(2) && occupiedCells == 8,
        "two L-shaped buildings interlock cleanly inside each other's notch (8 occupied cells)"
    )
}

// 5. Demolish frees all footprint cells and refunds configured 75% percentage
do {
    var w = GridWorld(width: 8, height: 8, treasury: 500, refundRate: 0.75, definitions: makeCityCatalog())
    _ = w.place(defID: "granary", origin: GridPoint(2, 2), rotation: .deg0) // cost 120 -> treasury 380
    let refund = w.demolish(instanceID: 1) // refund = 90 -> treasury 470
    let occupiedAfter = w.occupancy.filter { $0 != 0 }.count
    check(
        refund == 90 && w.treasury == 470 && occupiedAfter == 0 && w.buildings.isEmpty,
        "demolish clears all 6 cells and refunds exact 75% (90 gold -> 470)"
    )
}

// 6. Atomic move succeeds when new footprint overlaps OLD footprint of the SAME building
do {
    var w = GridWorld(width: 8, height: 8, treasury: 500, definitions: makeCityCatalog())
    _ = w.place(defID: "granary", origin: GridPoint(2, 2), rotation: .deg0) // (2..3, 2..4)
    // Shift right by 1 and rotate 90 deg -> (3..5, 2..3), overlapping (3,2) and (3,3) of itself!
    let res = w.move(instanceID: 1, to: GridPoint(3, 2), rotation: .deg90)
    let expectedCells = Set([GridPoint(3, 2), GridPoint(4, 2), GridPoint(5, 2), GridPoint(3, 3), GridPoint(4, 3), GridPoint(5, 3)])
    let actualCells = Set(w.buildings[1]?.cells ?? [])
    let totalOcc = w.occupancy.filter { $0 == 1 }.count
    check(
        res == .ok && actualCells == expectedCells && totalOcc == 6 && w.occupancy[2 * 8 + 2] == 0,
        "atomic self-overlapping move shifts and rotates building cleanly with exact 6 occupied cells"
    )
}

// 7. Failed move onto another building rolls back cleanly with zero corruption
do {
    var w = GridWorld(width: 8, height: 8, treasury: 500, definitions: makeCityCatalog())
    _ = w.place(defID: "house", origin: GridPoint(1, 1), rotation: .deg0)
    _ = w.place(defID: "house", origin: GridPoint(4, 1), rotation: .deg0)
    let hashBefore = w.stateHash()
    let res = w.move(instanceID: 1, to: GridPoint(3, 1), rotation: .deg0)
    check(
        res == .failed(.collision([2])) && w.stateHash() == hashBefore,
        "invalid move onto another building mutates nothing"
    )
}

// 8. Adjacency synergy counts river tiles and orthogonal neighbor buildings accurately and updates on demolish
do {
    var w = GridWorld(width: 8, height: 8, treasury: 500, definitions: makeCityCatalog())
    for y in 0..<8 { w.setTerrainTag(.water, at: GridPoint(0, y)) }
    // Farm at (1,1) touches 3 river tiles: (0,1), (0,2), (0,3) -> 3 * 10 = 30
    _ = w.place(defID: "farm", origin: GridPoint(1, 1), rotation: .deg0)
    let scoreRiverOnly = w.adjacencySynergyScore(instanceID: 1)
    // Add granary next to farm at (2,0) or (3,2): farm has (2,3), so granary at (3,2) touches (2,3) -> +15
    _ = w.place(defID: "granary", origin: GridPoint(3, 2), rotation: .deg0)
    let scoreWithGranary = w.adjacencySynergyScore(instanceID: 1)
    // Demolish granary -> bonus drops back to 30
    _ = w.demolish(instanceID: 2)
    let scoreAfterDemolish = w.adjacencySynergyScore(instanceID: 1)
    check(
        scoreRiverOnly == 30 && scoreWithGranary == 45 && scoreAfterDemolish == 30,
        "synergy score updates 30 -> 45 -> 30 as adjacent granary is placed and demolished"
    )
}

// 9. Power BFS propagates through conduits to distant houses
do {
    let (city, _) = buildDemoCity()
    let consumers = city.buildings.values.filter { city.catalog[$0.defID]?.requiresPower == true }
    let poweredConsumers = consumers.filter { city.isPowered(instanceID: $0.instanceID) }
    check(
        consumers.count == 7 && poweredConsumers.count == 7,
        "all 7 power-consuming buildings across the 12x9 city receive power via conduit BFS (\(poweredConsumers.count)/\(consumers.count))"
    )
}

// 10. Demolishing a choke-point conduit immediately unpowers ONLY the disconnected east subgraph
do {
    var (city, chokeID) = buildDemoCity()
    _ = city.demolish(instanceID: chokeID)
    let consumers = city.buildings.values.filter { city.catalog[$0.defID]?.requiresPower == true }
    let poweredCount = consumers.filter { city.isPowered(instanceID: $0.instanceID) }.count
    let unpoweredCount = consumers.count - poweredCount
    // West side stays powered (farm, workshop, granary, house = 4); East side unpowered (2 houses + granary = 3).
    print("power_cut: powered=\(poweredCount) unpowered=\(unpoweredCount) after demolishing choke conduit at (6,3)")
    check(
        poweredCount == 4 && unpoweredCount == 3,
        "demolishing choke conduit leaves 4 west buildings powered and 3 east buildings unpowered"
    )
}

// 11. Determinism across identical city builds and demolitions
do {
    func runCity() -> UInt64 {
        var (c, choke) = buildDemoCity()
        _ = c.demolish(instanceID: choke)
        return c.stateHash()
    }
    let h1 = runCity()
    let h2 = runCity()
    check(h1 == h2, "identical grid build + demolish runs produce bit-identical state hashes (\(String(h1, radix: 16)))")
}

// Benchmark for README: 5000 power BFS recomputations on a 32x32 grid with 180 conduit/building tiles
do {
    var w = GridWorld(width: 32, height: 32, treasury: 50_000, definitions: makeCityCatalog())
    _ = w.place(defID: "power_plant", origin: GridPoint(1, 1), rotation: .deg0)
    for x in 3..<30 {
        _ = w.place(defID: "conduit", origin: GridPoint(x, 2), rotation: .deg0)
    }
    for col in stride(from: 4, through: 28, by: 4) {
        for y in 3..<28 {
            _ = w.place(defID: "conduit", origin: GridPoint(col, y), rotation: .deg0)
        }
        for y in stride(from: 4, through: 24, by: 4) {
            _ = w.place(defID: "house", origin: GridPoint(col + 1, y), rotation: .deg0)
        }
    }
    let bCount = w.buildings.count
    let start = DispatchTime.now().uptimeNanoseconds
    var sink = 0
    for _ in 0..<2000 {
        w.recomputePowerNetwork()
        sink += w.poweredBuildingIDs.count
    }
    let elapsedUs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1000.0
    print(String(format: "bench: 2000 power BFS passes on 32x32 city (%d buildings) = %.1f us (%.2f us/pass, sink=%d)", bCount, elapsedUs, elapsedUs / 2000.0, sink))
}

if failed > 0 {
    print("\(passed) passed, \(failed) FAILED")
    exit(1)
}
print("\(passed)/\(passed) checks: all checks PASS")
