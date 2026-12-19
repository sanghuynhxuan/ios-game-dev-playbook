import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); failures += 1 } }

func cell(_ i: Int, _ g: CostGrid) -> (Int, Int) { (i % g.width, i / g.width) }

func demoGrid() -> CostGrid {
    var g = CostGrid(width: 44, height: 30)
    for y in 4..<26 { g.cost[g.index(18, y)] = 0 }           // long wall with a gap at top and bottom
    for x in 18..<32 { g.cost[g.index(x, 18)] = 0 }          // shelf
    for y in 5..<14 { for x in 24..<36 { g.cost[g.index(x, y)] = 4 } }   // mud patch
    for x in 6..<14 { g.cost[g.index(x, 10)] = 0 }
    return g
}

if CommandLine.arguments.contains("--dump") {
    let g = demoGrid()
    func emit(_ label: String, _ a: AStar) {
        let r = a.findPath(g, from: (3, 14), to: (40, 12))!
        print("run \(label) \(r.expanded) \(r.cost)")
        print("path " + r.path.map(String.init).joined(separator: " "))
        print("closed " + (0..<g.width * g.height).filter { r.closed[$0] }.map(String.init).joined(separator: " "))
        print("open " + r.open.map(String.init).joined(separator: " "))
    }
    print("grid \(g.width) \(g.height)")
    print("cost " + g.cost.map { String(Int($0)) }.joined(separator: ""))
    emit("A* octile", AStar())
    emit("Dijkstra (zero heuristic)", AStar(heuristic: .zero))
    exit(0)
}

if CommandLine.arguments.contains("--stats") {
    let open60 = CostGrid(width: 60, height: 60)
    for tb in [TieBreak.fifo, .preferDeeper] {
        let r = AStar(heuristic: .manhattan, diagonals: .never, tieBreak: tb).findPath(open60, from: (2, 2), to: (55, 50))!
        print("open 60x60 manhattan 4-dir tieBreak=\(tb): expanded \(r.expanded) cost \(r.cost)")
    }
    let hs: [(String, AStar)] = [("zero (Dijkstra)", AStar(heuristic: .zero)), ("chebyshev", AStar(heuristic: .chebyshev)), ("euclidean", AStar(heuristic: .euclidean)), ("octile", AStar(heuristic: .octile)), ("octile weight 2", AStar(heuristic: .octile, weight: 2)), ("octile weight 4", AStar(heuristic: .octile, weight: 4))]
    for (name, a) in hs {
        var exp = 0, cost: Float = 0, n = 0
        for seed in 0..<100 {
            let g = randomGrid(width: 64, height: 64, wallChance: 0.2, mudChance: 0.1, seed: UInt64(seed) &+ 300)
            if let r = a.findPath(g, from: (0, 0), to: (63, 63)) { exp += r.expanded; cost += r.cost; n += 1 }
        }
        print("\(name): avg expanded \(exp / max(n, 1)), avg cost \(String(format: "%.1f", cost / Float(max(n, 1)))) over \(n) solvable maps")
    }
    exit(0)
}

let dij = AStar(heuristic: .zero, diagonals: .noCornerCutting, tieBreak: .fifo)

// 1 straight line
do {
    let g = CostGrid(width: 20, height: 5)
    let r = AStar(heuristic: .manhattan, diagonals: .never).findPath(g, from: (0, 2), to: (19, 2))!
    check(r.path.count == 20 && abs(r.cost - 19) < 1e-4, "straight 4-connected line has 20 cells and cost 19")
}
// 2 diagonal cost
do {
    let g = CostGrid(width: 10, height: 10)
    let r = AStar().findPath(g, from: (0, 0), to: (9, 9))!
    check(r.path.count == 10 && abs(r.cost - 9 * AStar.sqrt2) < 1e-3, "pure diagonal costs 9 * sqrt2")
}
// 3 optimal vs Dijkstra on random weighted maps, several heuristics
do {
    var bad = 0, compared = 0
    for seed in 0..<60 {
        let g = randomGrid(width: 30, height: 30, wallChance: 0.22, mudChance: 0.15, seed: UInt64(seed))
        var rng = SplitMix64(seed: UInt64(seed) &+ 1000)
        func pick() -> (Int, Int) { (Int.random(in: 0..<30, using: &rng), Int.random(in: 0..<30, using: &rng)) }
        let s = pick(), t = pick()
        let ref = dij.findPath(g, from: s, to: t)
        for hh in [Heuristic.octile, .euclidean] {
            let r = AStar(heuristic: hh).findPath(g, from: s, to: t)
            if (ref == nil) != (r == nil) { bad += 1 } else if let a = ref, let b = r { compared += 1; if abs(a.cost - b.cost) > 1e-3 { bad += 1 } }
        }
    }
    check(bad == 0 && compared > 40, "octile and euclid are optimal vs Dijkstra on 60 random maps (compared \(compared), bad \(bad))")
}
// 4 manhattan 4-connected optimal
do {
    var bad = 0
    for seed in 0..<40 {
        let g = randomGrid(width: 25, height: 25, wallChance: 0.25, mudChance: 0.1, seed: UInt64(seed) &+ 500)
        let a = AStar(heuristic: .manhattan, diagonals: .never), d = AStar(heuristic: .zero, diagonals: .never)
        let x = a.findPath(g, from: (0, 0), to: (24, 24)), y = d.findPath(g, from: (0, 0), to: (24, 24))
        if (x == nil) != (y == nil) || (x != nil && abs(x!.cost - y!.cost) > 1e-3) { bad += 1 }
    }
    check(bad == 0, "manhattan with 4 directions is optimal")
}
// 5 unreachable
do {
    var g = CostGrid(width: 10, height: 10)
    for (x, y) in [(5, 4), (5, 5), (5, 6), (6, 4), (6, 6), (7, 4), (7, 5), (7, 6)] { g.cost[g.index(x, y)] = 0 }
    check(AStar().findPath(g, from: (0, 0), to: (6, 5)) == nil, "enclosed goal returns nil")
    check(AStar().findPath(g, from: (0, 0), to: (5, 5)) == nil, "blocked goal returns nil")
}
// 6 start equals goal
do {
    let g = CostGrid(width: 5, height: 5)
    let r = AStar().findPath(g, from: (2, 2), to: (2, 2))!
    check(r.path == [12] && r.cost == 0, "start equals goal gives one cell, cost 0")
}
// 7 no corner cutting
do {
    var violations = 0
    for seed in 0..<40 {
        let g = randomGrid(width: 25, height: 25, wallChance: 0.3, mudChance: 0, seed: UInt64(seed) &+ 77)
        guard let r = AStar().findPath(g, from: (0, 0), to: (24, 24)) else { continue }
        for k in 1..<max(1, r.path.count) {
            let (ax, ay) = cell(r.path[k - 1], g), (bx, by) = cell(r.path[k], g)
            if ax != bx && ay != by && !(g.walkable(bx, ay) && g.walkable(ax, by)) { violations += 1 }
        }
    }
    check(violations == 0, "no diagonal step squeezes past a wall corner")
}
// 8 diagonal gap rules
do {
    var g = CostGrid(width: 5, height: 5)
    for i in 0..<25 { g.cost[i] = 0 }
    g.cost[g.index(1, 1)] = 1; g.cost[g.index(2, 2)] = 1   // two cells touching only at a corner
    check(AStar(diagonals: .noCornerCutting).findPath(g, from: (1, 1), to: (2, 2)) == nil, "noCornerCutting refuses a diagonal between two walls")
    check(AStar(diagonals: .throughGaps).findPath(g, from: (1, 1), to: (2, 2)) != nil, "throughGaps allows it")
    g.cost[g.index(2, 1)] = 1
    check(AStar(diagonals: .ifEitherFree).findPath(g, from: (1, 1), to: (2, 2)) != nil, "ifEitherFree allows when one side is open")
}
// 9 weighted terrain prefers the road
do {
    var g = CostGrid(width: 21, height: 7)
    for x in 0..<21 { for y in 1..<7 { g.cost[g.index(x, y)] = 5 } }   // mud everywhere in the middle
    for x in 0..<21 { g.cost[g.index(x, 0)] = 1 }                       // road along the top row
    let r = AStar().findPath(g, from: (0, 3), to: (20, 3))!
    let usesRoad = r.path.filter { cell($0, g).1 == 0 }.count > 10
    check(usesRoad, "path walks the cheap road instead of cutting through mud")
}
// 10 tie breaking cuts expansions on open ground
do {
    let g = CostGrid(width: 60, height: 60)
    let fifo = AStar(heuristic: .manhattan, diagonals: .never, tieBreak: .fifo).findPath(g, from: (2, 2), to: (55, 50))!
    let deep = AStar(heuristic: .manhattan, diagonals: .never, tieBreak: .preferDeeper).findPath(g, from: (2, 2), to: (55, 50))!
    check(abs(fifo.cost - deep.cost) < 1e-3 && deep.expanded * 3 < fifo.expanded, "preferDeeper expands far fewer nodes (\(deep.expanded) vs \(fifo.expanded))")
}
// 11 informed heuristics beat Dijkstra
do {
    var eZero = 0, eOct = 0, eEuc = 0
    for seed in 0..<30 {
        let g = randomGrid(width: 40, height: 40, wallChance: 0.18, mudChance: 0, seed: UInt64(seed) &+ 900)
        if let a = dij.findPath(g, from: (0, 0), to: (39, 39)), let b = AStar().findPath(g, from: (0, 0), to: (39, 39)), let c = AStar(heuristic: .euclidean).findPath(g, from: (0, 0), to: (39, 39)) {
            eZero += a.expanded; eOct += b.expanded; eEuc += c.expanded
        }
    }
    check(eOct < eZero && eOct <= eEuc, "octile expanded \(eOct) <= euclid \(eEuc) < dijkstra \(eZero)")
}
// 12 weighted A* trades optimality for speed
do {
    var g = randomGrid(width: 50, height: 50, wallChance: 0.2, mudChance: 0.1, seed: 5)
    g.cost[0] = 1; g.cost[50 * 50 - 1] = 1
    if let opt = AStar().findPath(g, from: (0, 0), to: (49, 49)), let fast = AStar(weight: 3).findPath(g, from: (0, 0), to: (49, 49)) {
        check(fast.cost >= opt.cost - 1e-3 && fast.cost <= opt.cost * 3 + 1e-3 && fast.expanded <= opt.expanded, "weight 3 is within 3x of optimal and expands no more")
    } else { check(false, "weighted test map must be solvable") }
}
// 13 determinism
do {
    let g = randomGrid(width: 30, height: 30, wallChance: 0.2, mudChance: 0.1, seed: 12)
    check(AStar().findPath(g, from: (0, 0), to: (29, 29))?.path == AStar().findPath(g, from: (0, 0), to: (29, 29))?.path, "same input gives same path")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
