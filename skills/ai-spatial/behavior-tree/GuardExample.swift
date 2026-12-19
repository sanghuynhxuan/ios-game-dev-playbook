import Foundation

/// A guard on a 1D corridor. Positions are plain numbers so tests are easy to read.
struct GuardWorld: Traceable {
    var trace: [String] = []
    var time: Double = 0
    var guardX: Double = 0
    var playerX: Double = 100
    var playerHidden = false
    var lastSeenX: Double? = nil
    var sightRange = 8.0, attackRange = 1.5
    var speed = 1.0
    var waypoints: [Double] = [0, 10]
    var waypoint = 1
    var searchTicks = 0
    var windup = 0
    var hits = 0
    var canSee: Bool { !playerHidden && abs(playerX - guardX) <= sightRange }
    var distance: Double { abs(playerX - guardX) }
}

func moveToward(_ w: inout GuardWorld, _ x: Double) -> Bool {   // true when arrived
    let d = x - w.guardX
    if abs(d) <= w.speed { w.guardX = x; return true }
    w.guardX += d > 0 ? w.speed : -w.speed
    return false
}

/// Priority: 1 fight or chase what I can see, 2 investigate the last place I saw it, 3 patrol.
/// The root is reactive (memory: false) so a sighting interrupts a search at once.
func makeGuardTree() -> BTNode<GuardWorld> {
    typealias W = GuardWorld
    let attack = Action<W>("attack", onAbort: { $0.windup = 0 }) { w in
        w.windup += 1
        if w.windup >= 3 { w.windup = 0; w.hits += 1; return .success }
        return .running
    }
    let chase = Action<W>("chase") { w in _ = moveToward(&w, w.playerX); return .running }
    let fight = Selector<W>("fight", memory: false, [
        Sequence<W>("melee", memory: false, [Condition("inRange") { $0.distance <= $0.attackRange }, attack]),
        chase,
    ])
    let engage = Sequence<W>("engage", memory: false, [Condition("canSee") { $0.canSee }, fight])

    let goToLastSeen = Action<W>("goToLastSeen") { w in moveToward(&w, w.lastSeenX!) ? .success : .running }
    let lookAround = Action<W>("lookAround", onAbort: { $0.searchTicks = 0 }) { w in
        w.searchTicks += 1
        if w.searchTicks >= 3 { w.searchTicks = 0; return .success }
        return .running
    }
    let forget = Action<W>("forget") { w in w.lastSeenX = nil; return .success }
    let investigate = Sequence<W>("investigate", memory: true, [Condition("hasLastSeen") { $0.lastSeenX != nil }, goToLastSeen, lookAround, forget])

    let patrol = Action<W>("patrol") { w in
        if moveToward(&w, w.waypoints[w.waypoint]) { w.waypoint = (w.waypoint + 1) % w.waypoints.count }
        return .running
    }
    return Selector<W>("root", memory: false, [engage, investigate, patrol])
}

/// One AI frame: perception first (remember what we saw), then tick the tree.
@discardableResult
func tickGuard(_ w: inout GuardWorld, _ tree: BTNode<GuardWorld>) -> Status {
    if w.canSee { w.lastSeenX = w.playerX }
    w.trace.removeAll(keepingCapacity: true)
    w.time += 0.1
    return tree.tick(&w)
}
