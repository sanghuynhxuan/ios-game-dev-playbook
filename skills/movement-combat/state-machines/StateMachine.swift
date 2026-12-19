import Foundation

/// A hierarchical finite state machine over any Hashable state and event types.
/// - Transitions are stored on a state and inherited by all its children (the child's own entry wins).
/// - Moving between states runs exit() up to the lowest common ancestor, then enter() down to the target.
/// - A target that has children is resolved to its `initial` child.
final class StateMachine<S: Hashable, E: Hashable> {
    struct Edge {
        var to: S
        var guardFn: ((S) -> Bool)? = nil        // receives the current leaf state
    }

    private(set) var current: S
    private(set) var timeInState = 0.0

    var parent: (S) -> S? = { _ in nil }
    var initial: [S: S] = [:]                     // composite state -> default child
    var table: [S: [E: Edge]] = [:]
    var onEnter: [S: () -> Void] = [:]
    var onExit: [S: () -> Void] = [:]
    var onUpdate: [S: (Double) -> Void] = [:]

    init(start: S) { current = start }

    /// Active chain from the root down to `s`.
    func path(_ s: S) -> [S] {
        var out = [s]
        var p = parent(s)
        while let q = p { out.append(q); p = parent(q) }
        return out.reversed()
    }

    private func resolve(_ s: S) -> S {
        var t = s
        while let child = initial[t] { t = child }
        return t
    }

    /// Run enter() for the whole starting chain. Call once after wiring everything up.
    func start() { for s in path(current) { onEnter[s]?() } }

    /// Returns true if the event caused a transition.
    @discardableResult
    func send(_ event: E) -> Bool {
        var node: S? = current
        while let n = node {
            if let edge = table[n]?[event] {
                if let g = edge.guardFn, !g(current) { return false }
                transition(to: resolve(edge.to))
                return true
            }
            node = parent(n)
        }
        return false          // no state in the chain handles this event: ignored, not an error
    }

    private func transition(to target: S) {
        let from = path(current), to = path(target)
        var common = 0
        while common < from.count, common < to.count, from[common] == to[common] { common += 1 }
        // a self transition re-enters the state itself (but not its parents)
        if from == to { common -= 1 }
        for s in from[common...].reversed() { onExit[s]?() }
        current = target
        timeInState = 0
        for s in to[common...] { onEnter[s]?() }
    }

    /// Per frame: parents first, then the leaf.
    func update(dt: Double) {
        timeInState += dt
        for s in path(current) { onUpdate[s]?(dt) }
    }
}
