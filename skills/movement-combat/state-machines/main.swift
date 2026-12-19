import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

var log: [String] = []
func fresh() -> StateMachine<PState, PEvent> { log = []; let m = makePlatformer { log.append($0) }; return m }

// 1. start enters the whole chain
var m = fresh()
m.start()
check(log == ["enter alive", "enter grounded", "enter idle"] && m.current == .idle, "start enters alive, grounded, idle in that order")

// 2. sibling change does not touch the parent
log = []
check(m.send(.moveStart) && log == ["exit idle", "enter run"], "idle to run exits and enters only the leaf")

// 3. inherited transition crosses to another branch
log = []
let jumped = m.send(.jumpPress) && m.current == .jump
check(jumped && log == ["exit run", "exit grounded", "enter airborne", "enter jump"], "run to jump: exit run, exit grounded, enter airborne, enter jump (grounded is inherited)")

// 4. illegal events are ignored
log = []
check(!m.send(.land) && !m.send(.crouchDown) && m.current == .jump && log.isEmpty, "illegal events do nothing: no state change, no callbacks")

// 5. hit from deep inside lands on hurt, via the shared ancestor
log = []
check(m.send(.hit) && m.current == .hurt && log == ["exit jump", "exit airborne", "enter hurt"], "hit (defined on alive) works from jump and exits up to alive")

// 6. restart the stun with a self transition
log = []
check(m.send(.hit) && log == ["exit hurt", "enter hurt"], "hit while hurt re-enters hurt")

// 7. composite target resolves to its initial child
_ = m.send(.recover)
check(m.current == .idle, "recover targets grounded and resolves to idle")

// 8. guard: no jump from crouch
m = fresh(); m.start()
m.send(.crouchDown)
let refused = !m.send(.jumpPress) && m.current == .crouch
m.send(.crouchUp)
check(refused && m.send(.jumpPress) && m.current == .jump, "guard refuses jumpPress while crouching, allows it after standing up")

// 9. dead is absorbing
m = fresh(); m.start()
m.send(.die)
var moved = false
for e in [PEvent.moveStart, .moveStop, .crouchDown, .crouchUp, .jumpPress, .leftGround, .apex, .land, .hit, .recover, .die] { if m.send(e) { moved = true } }
check(m.current == .dead && !moved, "dead ignores every event")

// 10. time in state
m = fresh(); m.start()
m.update(dt: 0.25); m.update(dt: 0.25)
check(abs(m.timeInState - 0.5) < 1e-12, "timeInState accumulates")
m.send(.moveStart)
check(m.timeInState == 0, "timeInState resets on transition")

// 11. update order: parents before the leaf
var order: [String] = []
m.onUpdate[.alive] = { _ in order.append("alive") }
m.onUpdate[.grounded] = { _ in order.append("grounded") }
m.onUpdate[.run] = { _ in order.append("run") }
m.update(dt: 1.0 / 60)
check(order == ["alive", "grounded", "run"], "update runs root, parent, then leaf")

// 12. random walk: invariants over 20000 events (die excluded here, dead is covered by check 9)
struct LCG { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 33 } }
var rng = LCG(s: 42)
let events: [PEvent] = [.moveStart, .moveStop, .crouchDown, .crouchUp, .jumpPress, .leftGround, .apex, .land, .hit, .recover]
var stack: [String] = []
var balanced = true, leafOnly = true, accepted = 0
let m2 = makePlatformer { msg in
    let parts = msg.split(separator: " ", maxSplits: 1).map(String.init)
    if parts[0] == "enter" { stack.append(parts[1]) }
    else if stack.last == parts[1] { stack.removeLast() } else { balanced = false }
}
m2.start()
for _ in 0..<20000 {
    if m2.send(events[Int(rng.next() % UInt64(events.count))]) { accepted += 1 }
    if [PState.alive, .grounded, .airborne].contains(m2.current) { leafOnly = false }
    let chain = m2.path(m2.current).map { "\($0)" }
    if stack != chain { balanced = false }
}
check(balanced, "enter/exit callbacks always nest correctly and match the active chain")
check(leafOnly && accepted > 2000, "the machine only ever rests in leaf states (and the walk really moved)")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
