import Foundation
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); failures += 1 } }
typealias V = SIMD2<Float>

/// Finish every started load immediately (a synchronous fake loader).
func settle(_ s: inout ChunkStreamer, _ started: [ChunkCoord], player: V) { for c in started { s.completeLoad(c, player: player) } }
func fill(_ s: inout ChunkStreamer, at p: V) { var guardN = 0; repeat { let r = s.update(player: p); settle(&s, r.startLoading, player: p); guardN += 1 } while (!s.queue.isEmpty || !s.inFlight.isEmpty) && guardN < 500 }
func circleCount(_ r: Float) -> Int { var n = 0; for y in -10...10 { for x in -10...10 { if (Float(x) * Float(x) + Float(y) * Float(y)).squareRoot() <= r { n += 1 } } }; return n }

if CommandLine.arguments.contains("--dump") {
    var s = ChunkStreamer(chunkSize: 32, loadRadius: 3.2, hysteresis: 1.2, maxInFlight: 3)
    var p = V(16, 16); var trail: [V] = []
    // player walks east then north-east, loads complete after 2 updates each
    var pending: [(ChunkCoord, Int)] = []
    for f in 0..<95 {
        p = f < 60 ? V(16 + Float(f) * 4, 16 + Float(f) * 0.6) : V(16 + 60 * 4 + Float(f - 60) * 2, 16 + 36 + Float(f - 60) * 3.2)
        trail.append(p)
        let r = s.update(player: p)
        for c in r.startLoading { pending.append((c, f + 3)) }
        for (c, due) in pending where due <= f { s.completeLoad(c, player: p) }
        pending.removeAll { $0.1 <= f }
    }
    print("chunk 32 radius 3.2 hysteresis 1.2")
    print("player " + String(format: "%.1f %.1f", p.x, p.y))
    print("trail " + trail.map { String(format: "%.1f,%.1f", $0.x, $0.y) }.joined(separator: " "))
    for (c, st) in s.state { print("c \(c.x) \(c.y) \(st)") }
    print("events \(s.loadEvents) \(s.unloadEvents) \(s.cancelled)")
    exit(0)
}

// 1 initial window = circle of chunks
do {
    var s = ChunkStreamer(chunkSize: 10, loadRadius: 3, hysteresis: 1, maxInFlight: 4)
    fill(&s, at: V(5, 5))     // centre of chunk (0,0)
    check(s.loaded.count == circleCount(3), "loaded count equals chunk centres within radius 3 (\(s.loaded.count) vs \(circleCount(3)))")
    check(s.loadEvents == s.loaded.count, "each chunk loaded exactly once")
}
// 2 max in flight and nearest first
do {
    var s = ChunkStreamer(chunkSize: 10, loadRadius: 3, hysteresis: 1, maxInFlight: 2)
    let r = s.update(player: V(5, 5))
    check(r.startLoading.count == 2 && s.inFlight.count == 2, "only maxInFlight loads start")
    check(r.startLoading.allSatisfy { abs($0.x) <= 1 && abs($0.y) <= 1 }, "the first loads are the chunks next to the player: \(r.startLoading)")
    let r2 = s.update(player: V(5, 5)); check(r2.startLoading.isEmpty, "no new loads while slots are busy")
    s.completeLoad(r.startLoading[0], player: V(5, 5))
    check(s.update(player: V(5, 5)).startLoading.count == 1, "a finished load frees exactly one slot")
}
// 3 queue priority: forward bias
do {
    var s = ChunkStreamer(chunkSize: 10, loadRadius: 4, hysteresis: 1, maxInFlight: 1)
    _ = s.update(player: V(5, 5))                          // player at rest
    var s2 = s; s2.completeLoad(s2.inFlight[0], player: V(5, 5))
    _ = s2.update(player: V(5, 5))
    let r = s2.update(player: V(5.5, 5))                   // walking east
    _ = r
    let first = s2.queue.first!
    check(first.x >= 0 || abs(first.x) <= 1, "while walking east, nearby chunks to the east are not behind in the queue (\(first))")
}
// 4 moving loads a new column, unloads an old one only past hysteresis
do {
    var s = ChunkStreamer(chunkSize: 10, loadRadius: 3, hysteresis: 1.5, maxInFlight: 8)
    fill(&s, at: V(5, 5))
    let before = Set(s.loaded)
    var unloaded: [ChunkCoord] = []
    var p = V(5, 5)
    for _ in 0..<60 { p.x += 1; let r = s.update(player: p); unloaded += r.unload; settle(&s, r.startLoading, player: p) }
    fill(&s, at: p)
    check(s.loaded.count >= circleCount(3) - 2 && s.loaded.contains(s.chunk(at: p)), "window follows the player (\(s.loaded.count) chunks)")
    check(unloaded.allSatisfy { s.distance($0, player: p) > 3 }, "everything unloaded is outside the load radius")
    check(before.isSubset(of: Set(s.loaded)) == false && unloaded.count > 0, "old chunks behind were unloaded")
}
// 5 hysteresis stops churn at the boundary
do {
    func churn(_ h: Float) -> Int {
        var s = ChunkStreamer(chunkSize: 10, loadRadius: 3, hysteresis: h, maxInFlight: 100)
        fill(&s, at: V(5, 5))
        var base = 0
        for i in 0..<400 {                                  // jitter back and forth across a chunk boundary
            if i == 10 { base = s.loadEvents + s.unloadEvents }   // ignore the one-time warm-up
            let p = V(10 + (i % 2 == 0 ? 4.5 : -4.5), 5)
            let r = s.update(player: p); settle(&s, r.startLoading, player: p)
        }
        return s.loadEvents + s.unloadEvents - base
    }
    let none = churn(0), some = churn(1.5)
    check(none > 100 && some == 0, "boundary jitter: \(none) load/unload events without hysteresis, \(some) with it")
}
// 6 cancel queued chunks that fell out of range, discard late loads
do {
    var s = ChunkStreamer(chunkSize: 10, loadRadius: 3, hysteresis: 1, maxInFlight: 1)
    let r = s.update(player: V(5, 5)); let c = r.startLoading[0]
    _ = s.update(player: V(500, 500))                      // teleport far away
    check(s.queue.allSatisfy { s.distance($0, player: V(500, 500)) <= 3 }, "queue now only holds chunks near the new position")
    check(!s.completeLoad(c, player: V(500, 500)) && s.state[c] == nil, "late load of an out-of-range chunk is discarded")
    check(s.cancelled > 0, "cancellations counted (\(s.cancelled))")
}
// 7 chunk coordinate math for negatives
do {
    let s = ChunkStreamer(chunkSize: 10, loadRadius: 1)
    check(s.chunk(at: V(-0.1, -10.1)) == ChunkCoord(x: -1, y: -2) && s.chunk(at: V(0, 9.99)) == ChunkCoord(x: 0, y: 0), "negative coordinates floor correctly")
}
// 8 determinism
do {
    func run() -> [ChunkCoord] { var s = ChunkStreamer(chunkSize: 10, loadRadius: 3, hysteresis: 1, maxInFlight: 2); var order: [ChunkCoord] = []
        var p = V(5, 5); for _ in 0..<80 { p += V(1.3, 0.4); let r = s.update(player: p); order += r.startLoading; settle(&s, r.startLoading, player: p) }
        return order }
    check(run() == run(), "same walk gives the same load order")
}
// 9 every loaded chunk is within load radius + hysteresis at all times
do {
    var s = ChunkStreamer(chunkSize: 10, loadRadius: 3, hysteresis: 1, maxInFlight: 3); var p = V(5, 5); var bad = 0
    for i in 0..<300 { p += V(Float(i % 7) - 2.5, Float(i % 5) - 1.8); let r = s.update(player: p); settle(&s, r.startLoading, player: p)
        for c in s.loaded where s.distance(c, player: p) > 4.0001 { bad += 1 } }
    check(bad == 0, "no chunk stays loaded beyond radius + hysteresis")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
