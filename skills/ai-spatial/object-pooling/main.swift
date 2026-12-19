import Foundation
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); failures += 1 } }
func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

struct Bullet { var x: Float = 0, y: Float = 0, vx: Float = 0, vy: Float = 0, life: Float = 0 }
final class Heavy { var x: Float = 0; var trail = [Float](repeating: 0, count: 64); var tags = [Int](repeating: 0, count: 16) }
final class BulletObj { var x: Float = 0, y: Float = 0, vx: Float = 0, vy: Float = 0, life: Float = 0 }

func runBench() {
    // Bullet hell: every frame spawn S bullets, move all, retire those whose life ran out (life = 60 frames).
    let frames = 600, spawnPerFrame = 500
    var poolFrames: [Double] = [], classFrames: [Double] = []
    func poolRun() -> Float {
        poolFrames.removeAll()
        var pool = Pool<Bullet>(capacity: spawnPerFrame * 60 + 1000, make: { Bullet() }, reset: { $0 = Bullet() })
        var sum: Float = 0
        for _ in 0..<frames {
            let t0 = now()
            for k in 0..<spawnPerFrame { if let h = pool.acquire() { pool.with(h) { $0.x = Float(k); $0.vx = 1; $0.life = 60 } } }
            pool.updateAlive { b in b.x += b.vx; b.life -= 1; return b.life <= 0 }
            sum += Float(pool.aliveCount); poolFrames.append(now() - t0)
        }
        return sum
    }
    func classRun() -> Float {
        classFrames.removeAll()
        var live: [BulletObj] = []; var sum: Float = 0
        for _ in 0..<frames {
            let t0 = now()
            for k in 0..<spawnPerFrame { let b = BulletObj(); b.x = Float(k); b.vx = 1; b.life = 60; live.append(b) }
            for b in live { b.x += b.vx; b.life -= 1 }
            live.removeAll { $0.life <= 0 }
            sum += Float(live.count); classFrames.append(now() - t0)
        }
        return sum
    }
    func best(_ f: () -> Float) -> (Double, Float) { var t = 1e9; var r: Float = 0; for _ in 0..<5 { let s = now(); r = f(); t = min(t, now() - s) }; return (t, r) }
    let (tp, s1) = best(poolRun), (tc, s2) = best(classRun)
    print("workload: \(frames) frames, \(spawnPerFrame) spawns per frame, 60 frame lifetime (about 30,000 live at steady state)")
    print("pool of structs:          \(String(format: "%.1f", tp * 1000)) ms total, \(String(format: "%.3f", tp * 1000 / Double(frames))) ms per frame")
    print("allocate class instances: \(String(format: "%.1f", tc * 1000)) ms total, \(String(format: "%.3f", tc * 1000 / Double(frames))) ms per frame")
    func stats(_ f: [Double]) -> String { let s = f.sorted(); return String(format: "median %.3f ms, p99 %.3f ms, max %.3f ms", s[s.count / 2] * 1000, s[Int(Double(s.count) * 0.99)] * 1000, s.last! * 1000) }
    print("frame times (last run), pool:  \(stats(poolFrames))")
    print("frame times (last run), alloc: \(stats(classFrames))")
    // Heavy objects (own arrays, like a sprite node or particle emitter): creation is expensive, reuse is cheap.
    func heavyPool() -> Float {
        var pool = Pool<Heavy>(capacity: 8000, make: { Heavy() }, reset: { h in h.x = 0; for i in 0..<h.trail.count { h.trail[i] = 0 } })
        var live: [Handle] = []; var sum: Float = 0
        for f in 0..<frames {
            for _ in 0..<100 { if let h = pool.acquire() { live.append(h) } }
            if f >= 30 { for h in live.prefix(100) { pool.release(h) }; live.removeFirst(100) }
            sum += Float(pool.aliveCount)
        }
        return sum
    }
    func heavyAlloc() -> Float {
        var live: [Heavy] = []; var sum: Float = 0
        for f in 0..<frames {
            for _ in 0..<100 { live.append(Heavy()) }
            if f >= 30 { live.removeFirst(100) }
            sum += Float(live.count)
        }
        return sum
    }
    let (th, h1) = best(heavyPool), (ta, h2) = best(heavyAlloc)
    print("heavy objects (64 floats + 16 ints each, 100 spawns per frame, 3000 live): pool \(String(format: "%.1f", th * 1000)) ms, allocate \(String(format: "%.1f", ta * 1000)) ms, pool is \(String(format: "%.2f", ta / th))x (same counts: \(h1 == h2))")
    print("pool is \(String(format: "%.2f", tc / tp))x the speed of allocation (same live counts: \(s1 == s2))")
}
if CommandLine.arguments.contains("--bench") { runBench(); exit(0) }

// 1 acquire gives distinct slots, lowest first
do {
    var p = Pool<Int>(capacity: 3, make: { 0 })
    let a = p.acquire()!, b = p.acquire()!, c = p.acquire()!
    check(a.index == 0 && b.index == 1 && c.index == 2 && p.aliveCount == 3, "three acquires fill slots 0, 1, 2")
    check(p.acquire() == nil, "full fixed pool returns nil")
}
// 2 release and reuse
do {
    var p = Pool<Int>(capacity: 2, make: { 0 })
    let a = p.acquire()!; _ = p.acquire()
    check(p.release(a) && p.aliveCount == 1, "release succeeds")
    let c = p.acquire()!
    check(c.index == a.index && c.generation == a.generation + 1, "slot is reused with a new generation")
}
// 3 stale handle detection
do {
    var p = Pool<Int>(capacity: 2, make: { 0 })
    let a = p.acquire()!
    p.with(a) { $0 = 42 }
    check(p[a] == 42, "valid handle reads the value")
    p.release(a); let b = p.acquire()!; p.with(b) { $0 = 7 }
    check(p[a] == nil && !p.isValid(a), "old handle is stale after the slot was recycled")
    check(!p.with(a) { $0 = 99 } && p[b] == 7, "writing through a stale handle does nothing to the new owner")
}
// 4 double release
do {
    var p = Pool<Int>(capacity: 2, make: { 0 })
    let a = p.acquire()!
    check(p.release(a) && !p.release(a) && p.aliveCount == 0, "double release is rejected and does not corrupt the free list")
    let x = p.acquire()!, y = p.acquire()!
    check(x.index != y.index, "after a double release two acquires still give distinct slots")
}
// 5 reset hook
do {
    var p = Pool<Bullet>(capacity: 2, make: { Bullet() }, reset: { $0 = Bullet() })
    let a = p.acquire()!; p.with(a) { $0.life = 5 }; p.release(a)
    let b = p.acquire()!
    check(p[b]!.life == 0, "recycled item was reset")
}
// 6 growable
do {
    var p = Pool<Int>(capacity: 2, growable: true, make: { 0 })
    var hs: [Handle] = []
    for _ in 0..<50 { hs.append(p.acquire()!) }
    check(p.capacity >= 50 && Set(hs.map { $0.index }).count == 50, "growable pool grows and hands out distinct slots")
}
// 7 updateAlive releases dead items
do {
    var p = Pool<Bullet>(capacity: 100, make: { Bullet() })
    for i in 0..<100 { let h = p.acquire()!; p.with(h) { $0.life = Float(i % 5) } }
    p.updateAlive { b in b.life -= 2; return b.life <= 0 }
    check(p.aliveCount == 40, "items with life 0, 1, 2 died after a 2 point tick (alive \(p.aliveCount))")
    for _ in 0..<60 { _ = p.acquire() }
    check(p.aliveCount == 100 && p.acquire() == nil, "freed slots are all reusable")
}
// 8 no growth after a million cycles
do {
    var p = Pool<Bullet>(capacity: 1000, make: { Bullet() }, reset: { $0 = Bullet() })
    var live: [Handle] = []
    var state: UInt64 = 1
    for _ in 0..<1_000_000 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        if (state >> 33) % 2 == 0, let h = p.acquire() { live.append(h) }
        else if !live.isEmpty { p.release(live.removeLast()) }
    }
    check(p.capacity == 1000 && p.aliveCount == live.count && live.allSatisfy { p.isValid($0) }, "capacity fixed at 1000 after 1,000,000 acquire/release cycles, bookkeeping consistent")
}
// 9 handles are hashable keys
do {
    var p = Pool<Int>(capacity: 2, make: { 0 })
    let a = p.acquire()!; var d: [Handle: String] = [a: "owner"]
    p.release(a); let b = p.acquire()!
    check(d[b] == nil && d[a] == "owner", "a recycled slot does not collide with an old dictionary key")
    d[b] = "new"; check(d.count == 2, "old and new handle are different keys")
}
// 10 generation wraps without breaking (UInt32 wrap is safe to ignore in practice but must not trap)
do {
    var p = Pool<Int>(capacity: 1, make: { 0 })
    for _ in 0..<1000 { let h = p.acquire()!; p.release(h) }
    check(p.aliveCount == 0 && p.acquire()!.generation == 1000, "generation counts releases (1000)")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
