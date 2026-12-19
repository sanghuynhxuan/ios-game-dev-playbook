import Foundation

/// Handle = slot index + generation. A handle from before the slot was recycled no longer matches.
struct Handle: Equatable, Hashable { let index: Int32; let generation: UInt32 }

/// Fixed (or growable) pool of value-type items. No allocation after init when capacity is enough.
/// `acquire` and `release` are O(1). Stale or double-released handles are rejected, not trusted.
struct Pool<T> {
    private(set) var items: [T]
    private var generation: [UInt32]
    private var alive: [Bool]
    private var freeList: [Int32]
    private(set) var aliveCount = 0
    let growable: Bool
    private let make: () -> T
    private let reset: ((inout T) -> Void)?

    var capacity: Int { items.count }

    init(capacity: Int, growable: Bool = false, make: @escaping () -> T, reset: ((inout T) -> Void)? = nil) {
        items = (0..<capacity).map { _ in make() }
        generation = [UInt32](repeating: 0, count: capacity)
        alive = [Bool](repeating: false, count: capacity)
        freeList = (0..<capacity).reversed().map { Int32($0) }     // pop gives slot 0 first
        self.growable = growable; self.make = make; self.reset = reset
    }

    /// nil when the pool is full (and not growable). Decide a policy: drop the spawn, or recycle the oldest.
    mutating func acquire() -> Handle? {
        if freeList.isEmpty {
            guard growable else { return nil }
            let old = items.count, add = max(8, old)
            for i in 0..<add { items.append(make()); generation.append(0); alive.append(false); freeList.append(Int32(old + add - 1 - i)) }
        }
        let i = Int(freeList.removeLast())
        alive[i] = true; aliveCount += 1
        return Handle(index: Int32(i), generation: generation[i])
    }

    func isValid(_ h: Handle) -> Bool {
        let i = Int(h.index)
        return i >= 0 && i < items.count && alive[i] && generation[i] == h.generation
    }

    /// Returns false for stale handles and double releases.
    @discardableResult
    mutating func release(_ h: Handle) -> Bool {
        guard isValid(h) else { return false }
        let i = Int(h.index)
        alive[i] = false; generation[i] &+= 1; aliveCount -= 1
        reset?(&items[i])
        freeList.append(h.index)
        return true
    }

    subscript(h: Handle) -> T? {
        get { isValid(h) ? items[Int(h.index)] : nil }
    }

    /// Mutate in place; returns false if the handle is stale.
    @discardableResult
    mutating func with(_ h: Handle, _ body: (inout T) -> Void) -> Bool {
        guard isValid(h) else { return false }
        body(&items[Int(h.index)]); return true
    }

    /// Visit every live item, allowing mutation. Returning true from `body` releases the item (cheap "die" test).
    mutating func updateAlive(_ body: (inout T) -> Bool) {
        for i in 0..<items.count where alive[i] {
            if body(&items[i]) {
                alive[i] = false; generation[i] &+= 1; aliveCount -= 1
                reset?(&items[i]); freeList.append(Int32(i))
            }
        }
    }
}
