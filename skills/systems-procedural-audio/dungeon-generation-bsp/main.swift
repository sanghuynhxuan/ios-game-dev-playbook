import Foundation

var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
let P = BspParams()
let d = generate(P, seed: 7)

check(d.rooms.count >= 4, "seed 7 produced \(d.rooms.count) rooms (at least 4)")
check(d.rooms.allSatisfy { $0.x >= 1 && $0.y >= 1 && $0.x + $0.w <= P.width - 1 && $0.y + $0.h <= P.height - 1 }, "every room is inside the map with a border wall")
check(d.rooms.allSatisfy { $0.w >= P.minRoom && $0.h >= P.minRoom }, "every room is at least \(P.minRoom)x\(P.minRoom)")
var overlap = false
for i in 0..<d.rooms.count { for j in (i + 1)..<d.rooms.count where d.rooms[i].intersects(d.rooms[j]) { overlap = true } }
check(!overlap, "no two rooms overlap")

let f = flood(d, from: d.rooms[0].cx, d.rooms[0].cy)
check(f.count == walkableCount(d), "flood fill reaches all \(walkableCount(d)) walkable cells (connected)")
check(d.rooms.allSatisfy { f.dist[$0.cy * d.width + $0.cx] >= 0 }, "every room center is reachable")

// reproducibility
let d2 = generate(P, seed: 7), d3 = generate(P, seed: 8)
check(d.tiles == d2.tiles && d.rooms.count == d2.rooms.count, "same seed gives identical map")
check(d.tiles != d3.tiles, "different seed gives different map")

// many seeds: always connected, never a degenerate map
var bad = 0, minRooms = 99, maxRooms = 0
for s in 0..<300 {
    let m = generate(P, seed: UInt64(s))
    let fl = flood(m, from: m.rooms[0].cx, m.rooms[0].cy)
    if fl.count != walkableCount(m) { bad += 1 }
    minRooms = min(minRooms, m.rooms.count); maxRooms = max(maxRooms, m.rooms.count)
}
check(bad == 0, "300 seeds: all connected (\(bad) failures)")
check(minRooms >= 3 && maxRooms <= 24, "300 seeds: room count stays in \(minRooms) to \(maxRooms)")

// floor ratio sanity: dungeon is neither empty nor solid
let ratio = Double(walkableCount(d)) / Double(P.width * P.height)
check(ratio > 0.15 && ratio < 0.55, "walkable share \(String(format: "%.0f", ratio * 100))% is in a playable range")

// start and exit: farthest room by path distance
let farthest = d.rooms.max { f.dist[$0.cy * d.width + $0.cx] < f.dist[$1.cy * d.width + $1.cx] }!
check(f.dist[farthest.cy * d.width + farthest.cx] > 20, "exit room is \(f.dist[farthest.cy * d.width + farthest.cx]) steps from start")

if CommandLine.arguments.count > 2 && CommandLine.arguments[1] == "dump" {
    for (name, m, seed) in [("a", d, 7), ("b", generate(P, seed: 21), 21), ("c", generate(P, seed: 99), 99)] {
        let fl = flood(m, from: m.rooms[0].cx, m.rooms[0].cy)
        var s = "\(m.width) \(m.height) \(m.rooms[0].cx) \(m.rooms[0].cy)\n"
        let far = m.rooms.max { fl.dist[$0.cy * m.width + $0.cx] < fl.dist[$1.cy * m.width + $1.cx] }!
        s += "\(far.cx) \(far.cy)\n"
        for y in 0..<m.height { s += (0..<m.width).map { String(m[$0, y].rawValue) }.joined() + "\n" }
        try? s.write(toFile: CommandLine.arguments[2] + "/map_\(name).txt", atomically: true, encoding: .utf8)
        _ = seed
    }
}
if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
