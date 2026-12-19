import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); failures += 1 } }

let demoObstacles = [Circle(c: Vec2(50, 50), r: 9), Circle(c: Vec2(28, 70), r: 6), Circle(c: Vec2(72, 30), r: 7)]

if CommandLine.arguments.contains("--dump") {
    var agents = makeFlock(count: 70, seed: 21)
    var rng = SplitMix64(seed: 5)
    print("world 100")
    for o in demoObstacles { print("obstacle \(o.c.x) \(o.c.y) \(o.r)") }
    for step in 0..<(60 * 14) {
        stepFlock(&agents, obstacles: demoObstacles, params: FlockParams(), rng: &rng, dt: 1.0 / 60)
        if step % 4 == 0 { print("frame " + agents.map { String(format: "%.2f,%.2f,%.3f,%.3f", $0.pos.x, $0.pos.y, $0.vel.x, $0.vel.y) }.joined(separator: " ")) }
    }
    exit(0)
}

let dt: Float = 1.0 / 60

// 1 seek reaches the target
do {
    var a = Agent(pos: Vec2(0, 0)); var closest: Float = .infinity
    for _ in 0..<600 { integrate(&a, force: seek(a, Vec2(40, 10)), dt: dt); closest = min(closest, length(a.pos - Vec2(40, 10))) }
    check(closest < 1.0, "seek gets within 1 unit of the target (closest \(closest))")
}
// 2 arrive: stops, does not overshoot
do {
    var a = Agent(pos: Vec2(0, 0)); let t = Vec2(50, 0); var maxX: Float = 0
    for _ in 0..<900 { integrate(&a, force: arrive(a, t), dt: dt); maxX = max(maxX, a.pos.x) }
    check(length(a.vel) < 0.3 && length(a.pos - t) < 1.0, "arrive ends nearly stopped at the target (speed \(length(a.vel)), dist \(length(a.pos - t)))")
    check(maxX < t.x + 1.5, "arrive overshoots by less than 1.5 units (max x \(maxX))")
    var b = Agent(pos: Vec2(0, 0)); var bmax: Float = 0
    for _ in 0..<900 { integrate(&b, force: seek(b, t), dt: dt); bmax = max(bmax, b.pos.x) }
    check(bmax > maxX, "plain seek overshoots more than arrive (\(bmax) vs \(maxX))")
}
// 3 flee increases distance
do {
    var a = Agent(pos: Vec2(5, 5)); let th = Vec2(0, 0)
    let d0 = length(a.pos - th)
    for _ in 0..<120 { integrate(&a, force: flee(a, th), dt: dt) }
    check(length(a.pos - th) > d0 + 10, "flee moves away from the threat")
    check(flee(Agent(pos: Vec2(100, 0)), th, panicRadius: 10) == .zero, "flee ignores threats outside the panic radius")
}
// 4 wander: bounded speed, deterministic, seeds differ
do {
    func run(_ seed: UInt64) -> Vec2 {
        var a = Agent(pos: .zero); a.vel = Vec2(5, 0); var rng = SplitMix64(seed: seed)
        for _ in 0..<600 { let f = wander(&a, rng: &rng); integrate(&a, force: f, dt: dt); precondition(length(a.vel) <= a.maxSpeed + 1e-3) }
        return a.pos
    }
    check(run(1) == run(1), "wander with the same seed repeats exactly")
    check(run(1) != run(2), "different seeds give different wander paths")
}
// 5 separation spreads a packed group
do {
    var rng = SplitMix64(seed: 3)
    var g = (0..<30).map { _ in Agent(pos: Vec2(Float.random(in: 0...3, using: &rng), Float.random(in: 0...3, using: &rng))) }
    let before = minPairDistance(g)
    for _ in 0..<300 {
        let snap = g
        for i in 0..<g.count { integrate(&g[i], force: separation(snap[i], snap, radius: 4), dt: dt) }
    }
    check(minPairDistance(g) > max(before * 5, 1.0), "separation pushes packed agents apart (min distance \(before) -> \(minPairDistance(g)))")
}
// 6 alignment raises coherence
do {
    var rng = SplitMix64(seed: 4)
    var g = (0..<30).map { _ -> Agent in
        var a = Agent(pos: Vec2(Float.random(in: 0...5, using: &rng), Float.random(in: 0...5, using: &rng)))
        let ang = Float.random(in: 0..<(2 * .pi), using: &rng); a.vel = Vec2(cos(ang), sin(ang)) * 8; return a
    }
    let before = velocityCoherence(g)
    for _ in 0..<300 { let s = g; for i in 0..<g.count { integrate(&g[i], force: alignment(s[i], s), dt: dt) } }
    check(before < 0.5 && velocityCoherence(g) > 0.95, "alignment makes headings agree (\(before) -> \(velocityCoherence(g)))")
}
// 7 cohesion shrinks spread
do {
    var rng = SplitMix64(seed: 6)
    var g = (0..<30).map { _ in Agent(pos: Vec2(Float.random(in: 0...40, using: &rng), Float.random(in: 0...40, using: &rng))) }
    let before = spread(g)
    for _ in 0..<300 { let s = g; for i in 0..<g.count { integrate(&g[i], force: cohesion(s[i], s), dt: dt) } }
    check(spread(g) < before * 0.5, "cohesion pulls the group together (\(before) -> \(spread(g)))")
}
// 8 obstacle avoidance: seek through an obstacle without touching it
do {
    let obs = [Circle(c: Vec2(25, 0), r: 6)]
    for yOff: Float in [0, 0.5, -2, 3] {
        var a = Agent(pos: Vec2(0, yOff)); a.vel = Vec2(8, 0); var minD: Float = .infinity
        for _ in 0..<900 {
            let f = accumulate([obstacleAvoidance(a, obs), seek(a, Vec2(60, 0))], maxForce: a.maxForce)
            integrate(&a, force: f, dt: dt)
            minD = min(minD, length(a.pos - obs[0].c) - obs[0].r)
        }
        check(minD > 0 && a.pos.x > 55, "avoidance clears the obstacle and gets past (offset \(yOff): clearance \(minD), x \(a.pos.x))")
    }
}
// 9 speed and force limits
do {
    var a = Agent(pos: .zero); a.vel = Vec2(100, 0)
    integrate(&a, force: Vec2(1e6, 0), dt: dt)
    check(length(a.vel) <= a.maxSpeed + 1e-4, "speed is clamped to maxSpeed")
    var b = Agent(pos: .zero)
    integrate(&b, force: Vec2(1e6, 0), dt: 1)
    check(length(b.vel) <= b.maxForce + 1e-3, "one second of acceleration is limited by maxForce")
}
// 10 accumulate respects the budget and priority
do {
    let t = accumulate([Vec2(30, 0), Vec2(0, 30), Vec2(20, 20)], maxForce: 40)
    check(length(t) <= 40 + 1e-3, "blended force never exceeds the budget")
    check(t.x > 25 && t.y < 20, "first (higher priority) force is kept almost whole, later ones are squeezed")
}
// 11 flock: stays in the world, avoids obstacles, deterministic, groups up
do {
    func run(seed: UInt64) -> ([Agent], Float, Float) {
        var ag = makeFlock(count: 60, seed: 21); var rng = SplitMix64(seed: seed); var clear: Float = .infinity; var out: Float = 0
        for _ in 0..<(60 * 20) {
            stepFlock(&ag, obstacles: demoObstacles, params: FlockParams(), rng: &rng, dt: dt)
            for a in ag { for o in demoObstacles { clear = min(clear, length(a.pos - o.c) - o.r) }
                out = max(out, max(-a.pos.x, a.pos.x - 100, -a.pos.y, a.pos.y - 100)) }
        }
        return (ag, clear, out)
    }
    let (f1, clear, out) = run(seed: 9), (f2, _, _) = run(seed: 9)
    check(f1.map { $0.pos } == f2.map { $0.pos }, "flock simulation is deterministic for the same seeds")
    check(clear > -0.5, "no agent sinks deeper than 0.5 into an obstacle (min clearance \(clear))")
    check(out < 8, "boundary steering keeps the flock in the world (max overshoot \(out))")
    let start = makeFlock(count: 60, seed: 21)
    check(localCoherence(f1) > 0.85 && localCoherence(start) < 0.5, "neighbours end up heading the same way (local coherence \(localCoherence(start)) -> \(localCoherence(f1)))")
    check(minPairDistance(f1) > 0.3, "agents do not stack on top of each other (min distance \(minPairDistance(f1)))")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
