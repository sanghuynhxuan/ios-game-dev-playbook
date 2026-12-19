import Foundation

enum Status { case success, failure, running }

/// The context type must be able to record which nodes were ticked (cheap, and it makes tick order testable).
protocol Traceable { var trace: [String] { get set } }

class BTNode<C: Traceable> {
    let name: String
    init(_ name: String) { self.name = name }
    func tick(_ ctx: inout C) -> Status { fatalError("override") }
    /// Called when a higher priority branch interrupts this node while it was running.
    /// Must clear any internal "I am running" state.
    func abort(_ ctx: inout C) {}
}

// MARK: leaves

/// Runs `fn` every tick. Return .running while the work is in progress.
final class Action<C: Traceable>: BTNode<C> {
    private let fn: (inout C) -> Status
    private let onAbort: ((inout C) -> Void)?
    private var running = false
    init(_ name: String, onAbort: ((inout C) -> Void)? = nil, _ fn: @escaping (inout C) -> Status) {
        self.fn = fn; self.onAbort = onAbort; super.init(name)
    }
    override func tick(_ ctx: inout C) -> Status {
        ctx.trace.append(name)
        let s = fn(&ctx)
        running = (s == .running)
        return s
    }
    override func abort(_ ctx: inout C) {
        guard running else { return }
        running = false
        ctx.trace.append("abort:" + name)
        onAbort?(&ctx)
    }
}

/// Pure check, never returns .running.
final class Condition<C: Traceable>: BTNode<C> {
    private let fn: (C) -> Bool
    init(_ name: String, _ fn: @escaping (C) -> Bool) { self.fn = fn; super.init(name) }
    override func tick(_ ctx: inout C) -> Status {
        ctx.trace.append(name)
        return fn(ctx) ? .success : .failure
    }
}

// MARK: composites

/// Shared bookkeeping: `current` is the index of the child that returned .running last tick, or -1.
class Composite<C: Traceable>: BTNode<C> {
    let children: [BTNode<C>]
    /// memory == true: resume at the running child and skip earlier ones (cheaper, but blind to changes).
    /// memory == false ("reactive"): re-check from the first child every tick (responsive, a bit more work).
    let memory: Bool
    fileprivate var current = -1
    init(_ name: String, memory: Bool, _ children: [BTNode<C>]) {
        self.memory = memory; self.children = children; super.init(name)
    }
    override func abort(_ ctx: inout C) {
        if current >= 0 { children[current].abort(&ctx); current = -1 }
    }
    /// The tick ended at child `end` (or children.count if none). Abort a previously running child we did not return to.
    fileprivate func settle(_ end: Int, _ ctx: inout C) {
        if current >= 0 && current != end { children[current].abort(&ctx) }
    }
}

/// Succeeds when all children succeed, in order. Fails at the first failure.
final class Sequence<C: Traceable>: Composite<C> {
    override func tick(_ ctx: inout C) -> Status {
        var i = (memory && current >= 0) ? current : 0
        while i < children.count {
            switch children[i].tick(&ctx) {
            case .running: settle(i, &ctx); current = i; return .running
            case .failure: settle(i, &ctx); current = -1; return .failure
            case .success: i += 1
            }
        }
        settle(i, &ctx); current = -1
        return .success
    }
}

/// Tries children in priority order. Succeeds at the first success.
final class Selector<C: Traceable>: Composite<C> {
    override func tick(_ ctx: inout C) -> Status {
        var i = (memory && current >= 0) ? current : 0
        while i < children.count {
            switch children[i].tick(&ctx) {
            case .running: settle(i, &ctx); current = i; return .running
            case .success: settle(i, &ctx); current = -1; return .success
            case .failure: i += 1
            }
        }
        settle(i, &ctx); current = -1
        return .failure
    }
}

// MARK: decorators

final class Inverter<C: Traceable>: BTNode<C> {
    let child: BTNode<C>
    init(_ child: BTNode<C>) { self.child = child; super.init("not(" + child.name + ")") }
    override func tick(_ ctx: inout C) -> Status {
        switch child.tick(&ctx) { case .success: return .failure; case .failure: return .success; case .running: return .running }
    }
    override func abort(_ ctx: inout C) { child.abort(&ctx) }
}

/// Turns failure into success ("try this, but never block the sequence").
final class Succeeder<C: Traceable>: BTNode<C> {
    let child: BTNode<C>
    init(_ child: BTNode<C>) { self.child = child; super.init("ok(" + child.name + ")") }
    override func tick(_ ctx: inout C) -> Status { child.tick(&ctx) == .running ? .running : .success }
    override func abort(_ ctx: inout C) { child.abort(&ctx) }
}

/// Runs the child until it has succeeded `times` times (returns .running in between). A failure fails the repeater.
final class Repeater<C: Traceable>: BTNode<C> {
    let child: BTNode<C>, times: Int
    private var done = 0
    init(_ times: Int, _ child: BTNode<C>) { self.child = child; self.times = times; super.init("repeat\(times)(" + child.name + ")") }
    override func tick(_ ctx: inout C) -> Status {
        switch child.tick(&ctx) {
        case .failure: done = 0; return .failure
        case .running: return .running
        case .success:
            done += 1
            if done >= times { done = 0; return .success }
            return .running
        }
    }
    override func abort(_ ctx: inout C) { done = 0; child.abort(&ctx) }
}

/// After the child succeeds, fail immediately (without running it) until `seconds` have passed.
final class Cooldown<C: Traceable>: BTNode<C> {
    let child: BTNode<C>, seconds: Double, now: (C) -> Double
    private var readyAt = -Double.infinity
    init(_ seconds: Double, now: @escaping (C) -> Double, _ child: BTNode<C>) {
        self.child = child; self.seconds = seconds; self.now = now; super.init("cooldown(" + child.name + ")")
    }
    override func tick(_ ctx: inout C) -> Status {
        if now(ctx) < readyAt { return .failure }
        let s = child.tick(&ctx)
        if s == .success { readyAt = now(ctx) + seconds }
        return s
    }
    override func abort(_ ctx: inout C) { child.abort(&ctx) }
}
