import Foundation

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { print("FAIL: \(msg)"); failures += 1 } }

struct Ctx: Traceable {
    var trace: [String] = []
    var time = 0.0
    var flag = false
    var counter = 0
}
typealias N = BTNode<Ctx>
func ok(_ n: String) -> N { Action<Ctx>(n) { _ in .success } }
func bad(_ n: String) -> N { Action<Ctx>(n) { _ in .failure } }
/// Returns .running for `ticks - 1` calls, then .success.
func slow(_ n: String, _ ticks: Int, onAbort: ((inout Ctx) -> Void)? = nil) -> N {
    var left = ticks
    return Action<Ctx>(n, onAbort: { left = ticks; onAbort?(&$0) }) { _ in left -= 1; if left <= 0 { left = ticks; return .success }; return .running }
}
func run(_ t: N, _ c: inout Ctx) -> (Status, [String]) { c.trace = []; let s = t.tick(&c); return (s, c.trace) }

if CommandLine.arguments.contains("--demo") {
    var w = GuardWorld(); let tree = makeGuardTree()
    for step in 0..<40 {
        if step == 6 { w.playerX = 18 }
        if step == 12 { w.playerHidden = true }
        let s = tickGuard(&w, tree)
        print(step, String(format: "guard %.1f", w.guardX), s, w.trace.joined(separator: " > "))
    }
    exit(0)
}

// 1 sequence order and early exit
do {
    var c = Ctx()
    let (s, tr) = run(Sequence<Ctx>("seq", memory: false, [ok("a"), ok("b"), ok("c")]), &c)
    check(s == .success && tr == ["a", "b", "c"], "sequence ticks children in order and succeeds")
    let (s2, tr2) = run(Sequence<Ctx>("seq", memory: false, [ok("a"), bad("b"), ok("c")]), &c)
    check(s2 == .failure && tr2 == ["a", "b"], "sequence stops at the first failure and never ticks c")
}
// 2 selector order and early exit
do {
    var c = Ctx()
    let (s, tr) = run(Selector<Ctx>("sel", memory: false, [bad("a"), ok("b"), ok("c")]), &c)
    check(s == .success && tr == ["a", "b"], "selector stops at the first success")
    let (s2, tr2) = run(Selector<Ctx>("sel", memory: false, [bad("a"), bad("b")]), &c)
    check(s2 == .failure && tr2 == ["a", "b"], "selector fails when every child fails")
}
// 3 running with memory resumes, skipping earlier children
do {
    var c = Ctx()
    let t = Sequence<Ctx>("seq", memory: true, [ok("a"), slow("b", 3), ok("c")])
    check(run(t, &c) == (.running, ["a", "b"]), "tick 1: a then b runs")
    check(run(t, &c) == (.running, ["b"]), "tick 2 (memory): a is skipped, b continues")
    check(run(t, &c) == (.success, ["b", "c"]), "tick 3: b finishes, c runs, sequence succeeds")
    check(run(t, &c) == (.running, ["a", "b"]), "tick 4: memory was reset, starts again at a")
}
// 4 reactive re-checks earlier children every tick
do {
    var c = Ctx()
    let t = Sequence<Ctx>("seq", memory: false, [ok("a"), slow("b", 3), ok("c")])
    _ = run(t, &c)
    check(run(t, &c) == (.running, ["a", "b"]), "reactive sequence re-ticks a every frame")
}
// 5 interruption calls abort exactly once and runs the fallback
do {
    var c = Ctx(); var aborted = 0
    let cond = Condition<Ctx>("enemyNear") { $0.flag }
    let t = Selector<Ctx>("root", memory: false, [
        Sequence<Ctx>("fight", memory: false, [cond, slow("swing", 5, onAbort: { _ in aborted += 1 })]),
        Action<Ctx>("idle") { _ in .running },
    ])
    c.flag = true
    check(run(t, &c) == (.running, ["enemyNear", "swing"]), "fight starts")
    check(run(t, &c) == (.running, ["enemyNear", "swing"]), "fight continues")
    c.flag = false
    let (s, tr) = run(t, &c)
    check(s == .running && tr == ["enemyNear", "abort:swing", "idle"], "enemy gone: swing aborted, idle runs (\(tr))")
    _ = run(t, &c)
    check(aborted == 1, "onAbort called exactly once (\(aborted))")
}
// 6 memory selector is blind to a higher priority change until the running child ends
do {
    var c = Ctx()
    let t = Selector<Ctx>("sel", memory: true, [Sequence<Ctx>("urgent", memory: false, [Condition("flag") { $0.flag }, ok("act")]), slow("long", 3)])
    _ = run(t, &c); c.flag = true
    check(run(t, &c) == (.running, ["long"]), "memory selector keeps the low priority child running")
    let t2 = Selector<Ctx>("sel", memory: false, [Sequence<Ctx>("urgent", memory: false, [Condition("flag") { $0.flag }, ok("act")]), slow("long", 3)])
    c.flag = false; _ = run(t2, &c); c.flag = true
    let (s, tr) = run(t2, &c)
    check(s == .success && tr == ["flag", "act", "abort:long"], "reactive selector switches to the urgent branch at once and aborts long (\(tr))")
}
// 7 decorators
do {
    var c = Ctx()
    check(run(Inverter<Ctx>(ok("a")), &c).0 == .failure && run(Inverter<Ctx>(bad("a")), &c).0 == .success, "inverter flips success and failure")
    check(run(Succeeder<Ctx>(bad("a")), &c).0 == .success, "succeeder turns failure into success")
    let r = Repeater<Ctx>(3, ok("a"))
    check(run(r, &c).0 == .running && run(r, &c).0 == .running && run(r, &c).0 == .success, "repeater(3) runs twice then succeeds on the third")
    let cd = Cooldown<Ctx>(1.0, now: { $0.time }, ok("fire"))
    c.time = 0; check(run(cd, &c) == (.success, ["fire"]), "cooldown: first call fires")
    c.time = 0.5; check(run(cd, &c) == (.failure, []), "cooldown: blocked at 0.5 s, child not ticked")
    c.time = 1.2; check(run(cd, &c).0 == .success, "cooldown: fires again after 1 s")
}
// 8 guard scenario: patrol, spot, attack, hide, search, resume
do {
    var w = GuardWorld(); let tree = makeGuardTree()
    for _ in 0..<5 { tickGuard(&w, tree) }
    check(w.trace == ["canSee", "hasLastSeen", "patrol"] || w.trace.last == "patrol", "alone: guard patrols (\(w.trace))")
    check(w.guardX > 4, "patrol moves the guard along the corridor (x \(w.guardX))")
    w.playerX = 12                                        // 7 away from the guard at x=5: inside sight range 8
    tickGuard(&w, tree)
    check(w.trace.contains("chase") && w.lastSeenX == 12, "spotted: chase, last seen remembered")
    for _ in 0..<20 { tickGuard(&w, tree) }
    check(w.hits >= 1 && abs(w.guardX - w.playerX) <= 1.5, "chased the player down and landed a hit (hits \(w.hits))")
    // interrupted attack: player runs away mid windup
    w.hits = 0; w.windup = 0; w.guardX = 15; w.playerX = 15.5
    tickGuard(&w, tree); tickGuard(&w, tree)
    check(w.windup == 2, "windup is progressing (\(w.windup))")
    w.playerX = 22
    tickGuard(&w, tree)
    check(w.trace.contains("abort:attack") && w.windup == 0 && w.trace.contains("chase"), "player left melee range: attack aborted, guard chases (\(w.trace))")
    // hide: guard goes to LAST SEEN spot, not the player's real position
    w.playerHidden = true; let seen = w.lastSeenX!; w.playerX = 3
    for _ in 0..<40 { if w.lastSeenX == nil { break }; tickGuard(&w, tree) }
    check(seen == 22 && w.lastSeenX == nil, "guard searched the remembered spot then forgot it")
    check(abs(w.guardX - 22) < 12, "guard walked to the last seen position, not to the hidden player (x \(w.guardX))")
}
// 9 search interrupted by a new sighting
do {
    var w = GuardWorld(); let tree = makeGuardTree()
    w.lastSeenX = 6; w.playerHidden = true; w.playerX = 40
    for _ in 0..<3 { tickGuard(&w, tree) }
    check(w.trace.contains("goToLastSeen") || w.trace.contains("lookAround"), "investigating (\(w.trace))")
    w.playerHidden = false; w.playerX = w.guardX + 5
    tickGuard(&w, tree)
    check(w.trace.first == "canSee" && w.trace.contains("chase"), "a new sighting interrupts the search the same frame (\(w.trace))")
}
// 10 determinism
do {
    func trace() -> [[String]] {
        var w = GuardWorld(); let tree = makeGuardTree(); var out: [[String]] = []
        for i in 0..<60 { if i == 8 { w.playerX = 14 }; if i == 25 { w.playerHidden = true }; tickGuard(&w, tree); out.append(w.trace) }
        return out
    }
    check(trace() == trace(), "same inputs give identical tick traces")
}
if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("all checks PASS")
