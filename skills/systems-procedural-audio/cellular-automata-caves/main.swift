import Foundation

var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
let P = CaveParams()
var edgeByStage: [Int: Int] = [:], floorByStage: [Int: Int] = [:]
var snapshots: [Int: Grid] = [:]
let (cave, used) = generateCave(P, seed: 4) { i, g in edgeByStage[i] = edgeCount(g); floorByStage[i] = g.floorCount; snapshots[i] = g }

print("edges by pass: \((0...P.passes).map { String(edgeByStage[$0] ?? -1) }.joined(separator: ", "))")
check(edgeByStage[0]! > 2 * edgeByStage[P.passes]!, "smoothing removes wall roughness (edges \(edgeByStage[0]!) to \(edgeByStage[P.passes]!))")
check((1...P.passes).allSatisfy { edgeByStage[$0]! <= edgeByStage[$0 - 1]! }, "each pass does not add roughness")

let r = regions(cave)
check(r.sizes.count == 1, "after keepLargest there is exactly 1 region (found \(r.sizes.count))")
let before = regions(snapshots[P.passes]!)
check(r.sizes[0] == before.sizes.max()!, "kept region is the largest one (\(r.sizes[0]) of \(before.sizes.reduce(0, +)) floor cells)")
var seedsWithIslands = 0
for s in 0..<50 {
    var last: Grid? = nil
    _ = generateCave(P, seed: UInt64(s)) { i, g in if i == P.passes { last = g } }
    if regions(last!).sizes.count > 1 { seedsWithIslands += 1 }
}
check(seedsWithIslands >= 10, "\(seedsWithIslands) of 50 raw caves had disconnected islands, so keepLargest is needed")

var borderOK = true
for x in 0..<P.w { if !cave[x, 0] || !cave[x, P.h - 1] { borderOK = false } }
for y in 0..<P.h { if !cave[0, y] || !cave[P.w - 1, y] { borderOK = false } }
check(borderOK, "outer border is solid rock")

let share = Double(cave.floorCount) / Double(P.w * P.h)
check(share >= P.minFloorShare && share < 0.7, "floor share \(String(format: "%.0f", share * 100))% in playable range")

let again = generateCave(P, seed: 4)
check(again.grid.wall == cave.wall && again.usedSeed == used, "same seed, same cave")

var allOK = true, retries = 0
for s in 0..<200 {
    let c = generateCave(P, seed: UInt64(s))
    if c.usedSeed != UInt64(s) { retries += 1 }
    if regions(c.grid).sizes.count != 1 || Double(c.grid.floorCount) / Double(P.w * P.h) < P.minFloorShare { allOK = false }
}
check(allOK, "200 seeds: always one region and enough floor (\(retries) needed a retry)")

// dense noise, birth 5: cave collapses, retry loop cannot spin forever with sane params
var dense = P; dense.initialWall = 0.40
check(Double(generateCave(dense, seed: 3).grid.floorCount) / Double(P.w * P.h) >= P.minFloorShare, "lower initial rock density also works")

if CommandLine.arguments.count > 2 && CommandLine.arguments[1] == "dump" {
    var s = "\(P.w) \(P.h)\n"
    for key in [0, 1, 3, P.passes] { let g = snapshots[key]!; s += "stage \(key)\n"; for y in 0..<P.h { s += (0..<P.w).map { g[$0, y] ? "1" : "0" }.joined() + "\n" } }
    s += "final\n"; for y in 0..<P.h { s += (0..<P.w).map { cave[$0, y] ? "1" : "0" }.joined() + "\n" }
    try? s.write(toFile: CommandLine.arguments[2] + "/stages.txt", atomically: true, encoding: .utf8)
}
if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
