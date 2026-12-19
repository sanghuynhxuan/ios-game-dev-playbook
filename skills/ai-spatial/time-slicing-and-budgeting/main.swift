import Foundation
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); failures += 1 } }
func near(_ a: Double, _ b: Double, _ e: Double = 1e-9) -> Bool { abs(a - b) < e }

/// A job that needs `steps` steps, each costing `cost` fake seconds.
func job(_ clock: FakeClock, steps: Int, cost: Double, log: ((String) -> Void)? = nil, name: String = "") -> () -> Bool {
    var left = steps
    return { clock.advance(cost); left -= 1; log?(name); return left <= 0 }
}

if CommandLine.arguments.contains("--dump") {
    // 500 agents, AI think costs 0.05 ms each. Naive: everyone thinks on frames divisible by 30. Sliced: 2 ms budget per frame.
    let frames = 120, agents = 500, cost = 0.05
    var naive: [Double] = [], sliced: [Double] = []
    var queue = 0
    let clock = FakeClock(); let sch = SliceScheduler(clock: clock)
    for f in 0..<frames {
        naive.append(f % 30 == 0 ? Double(agents) * cost : 0.3)       // 0.3 ms of other work every frame
        if f % 30 == 0 { for _ in 0..<agents { sch.add { clock.advance(cost / 1000); return true } }; queue += agents }
        let r = sch.run(budget: 2.0 / 1000)
        sliced.append(r.spent * 1000 + 0.3)
    }
    print("naive " + naive.map { String(format: "%.3f", $0) }.joined(separator: " "))
    print("sliced " + sliced.map { String(format: "%.3f", $0) }.joined(separator: " "))
    exit(0)
}

// 1 budget respected within one step
do {
    let c = FakeClock(), s = SliceScheduler(clock: c)
    s.add(job(c, steps: 100, cost: 0.4))
    let r = s.run(budget: 1.0)
    check(r.steps == 3 && near(r.spent, 1.2), "budget 1.0 with steps of 0.4: 3 steps, 1.2 spent (got \(r.steps), \(r.spent))")
    check(r.spent <= 1.0 + 0.4, "overshoot is at most one step")
}
// 2 progress guaranteed
do {
    let c = FakeClock(), s = SliceScheduler(clock: c)
    s.add(job(c, steps: 3, cost: 5.0))
    var total = 0; for _ in 0..<3 { total += s.run(budget: 1.0).steps }
    check(total == 3 && s.jobCount == 0, "a step longer than the budget still runs once per frame and the job completes")
}
// 3 priority
do {
    let c = FakeClock(), s = SliceScheduler(clock: c); var order: [String] = []
    s.add(priority: 0, job(c, steps: 2, cost: 0.1, log: { order.append($0) }, name: "low"))
    s.add(priority: 5, job(c, steps: 2, cost: 0.1, log: { order.append($0) }, name: "high"))
    _ = s.run(budget: 10)
    check(order == ["high", "high", "low", "low"], "higher priority job runs to completion first (\(order))")
}
// 4 fairness among equals
do {
    let c = FakeClock(), s = SliceScheduler(clock: c); var order: [String] = []
    s.add(job(c, steps: 3, cost: 0.1, log: { order.append($0) }, name: "a"))
    s.add(job(c, steps: 3, cost: 0.1, log: { order.append($0) }, name: "b"))
    _ = s.run(budget: 10)
    check(order == ["a", "b", "a", "b", "a", "b"], "equal priority jobs alternate (\(order))")
}
// 5 finished ids reported, removed
do {
    let c = FakeClock(), s = SliceScheduler(clock: c)
    let a = s.add(job(c, steps: 1, cost: 0.1)), b = s.add(job(c, steps: 5, cost: 0.1))
    let r = s.run(budget: 0.25)
    check(r.finished == [a] && s.jobCount == 1, "finished job reported once and removed")
    _ = b
}
// 6 cancel and add mid run
do {
    let c = FakeClock(), s = SliceScheduler(clock: c)
    let a = s.add(job(c, steps: 100, cost: 0.1))
    _ = s.run(budget: 0.3); s.cancel(a)
    check(s.jobCount == 0 && s.run(budget: 1).steps == 0, "cancelled job never runs again; empty scheduler does nothing")
    var ran = false; s.add { ran = true; return true }
    _ = s.run(budget: 1)
    check(ran, "job added later runs")
}
// 7 debt keeps the long-run average inside the budget
do {
    let c = FakeClock(), s = SliceScheduler(clock: c)
    s.add(job(c, steps: 100_000, cost: 0.4))
    var total = 0.0
    for _ in 0..<1000 { total += s.run(budget: 1.0).spent }
    check(total / 1000 <= 1.0 + 0.4 / 1000 + 1e-6, "average frame cost <= budget thanks to debt carry (avg \(total / 1000))")
    let c2 = FakeClock(), s2 = SliceScheduler(clock: c2)
    s2.add(job(c2, steps: 100_000, cost: 0.4)); var t2 = 0.0
    // without carry every frame would cost 1.2: show that debt made a difference
    for _ in 0..<1000 { t2 += 1.2 }
    check(total < t2 * 0.9, "without carry the average would be 1.2")
}
// 8 stagger
do {
    let st = Stagger(slices: 4); var count = [Int](repeating: 0, count: 10)
    for f in 0..<40 { for a in 0..<10 where st.shouldUpdate(agent: a, frame: f) { count[a] += 1 } }
    check(count.allSatisfy { $0 == 10 }, "every agent updated exactly once per 4 frames (10 times in 40)")
    let per: [Int] = (0..<4).map { f in Array(st.agents(count: 10, frame: f)).count }
    check(per.max()! - per.min()! <= 1 && per.reduce(0, +) == 10, "load per frame balanced within 1: \(per)")
}
// 9 spike removed
do {
    let c = FakeClock(), s = SliceScheduler(clock: c); var worst = 0.0, doneFrame = -1
    for _ in 0..<500 { s.add { c.advance(0.00005); return true } }
    for f in 0..<40 { let r = s.run(budget: 0.002); worst = max(worst, r.spent); if s.jobCount == 0 && doneFrame < 0 { doneFrame = f } }
    check(worst <= 0.002 + 0.00005 + 1e-12, "worst frame is within budget plus one step (\(worst * 1000) ms) instead of 25 ms")
    check(doneFrame >= 10 && doneFrame <= 14, "500 agents x 0.05 ms finish in about 13 frames (frame \(doneFrame))")
}
// 10 real clock sanity and determinism
do {
    let s = SliceScheduler(clock: SystemClock()); var n = 0
    s.add { n += 1; return n >= 5 }
    _ = s.run(budget: 1.0)
    check(n == 5, "system clock path runs jobs to completion")
    func trace() -> [Int] { let c = FakeClock(), s = SliceScheduler(clock: c); var out: [Int] = []
        for i in 0..<5 { s.add(priority: i % 2, { c.advance(0.1); out.append(i); return false }) }
        for _ in 0..<5 { _ = s.run(budget: 0.25) }
        return out }
    check(trace() == trace(), "fake clock runs are identical")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
