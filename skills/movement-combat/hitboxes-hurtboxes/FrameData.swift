import Foundation

/// Axis-aligned box, (x, y) is the minimum corner.
struct Rect {
    var x: Double, y: Double, w: Double, h: Double
    var maxX: Double { x + w }
    var maxY: Double { y + h }
    /// Strict overlap: boxes that only touch along an edge do not count.
    func overlaps(_ o: Rect) -> Bool { x < o.maxX && maxX > o.x && y < o.maxY && maxY > o.y }
    /// Place a box defined relative to an attacker at `origin`, facing +1 (right) or -1 (left).
    func placed(at origin: (x: Double, y: Double), facing: Int) -> Rect {
        let wx = facing >= 0 ? origin.x + x : origin.x - x - w
        return Rect(x: wx, y: origin.y + y, w: w, h: h)
    }
}

/// Frame data for one move, counted in fixed 60 Hz frames, boxes defined for an attacker facing right.
struct AttackData {
    var name: String
    var startup: Int
    var active: Int
    var recovery: Int
    var hitboxes: [Rect]          // one per active frame; if shorter, the last one repeats
    var damage: Double
    var hitstun: Int              // frames the victim is stunned

    var totalFrames: Int { startup + active + recovery }

    /// Hit-stun left minus the attacker's remaining recovery when the hit lands on active frame `index` (0-based).
    /// Positive: attacker acts first (plus on hit). Negative: the victim can punish.
    func advantageOnHit(activeIndex index: Int) -> Int {
        hitstun - ((active - 1 - index) + recovery)
    }
}

enum Phase { case startup, active, recovery, done }

struct AttackInstance {
    let data: AttackData
    private(set) var frame = 0                     // frames already played; the current frame is `frame`
    private(set) var alreadyHit = Set<Int>()       // victims struck by THIS swing

    init(_ data: AttackData) { self.data = data }

    var phase: Phase {
        if frame < data.startup { return .startup }
        if frame < data.startup + data.active { return .active }
        if frame < data.totalFrames { return .recovery }
        return .done
    }

    mutating func tick() { frame += 1 }

    /// The hitbox in world space, only during active frames.
    func worldHitbox(origin: (x: Double, y: Double), facing: Int) -> Rect? {
        guard phase == .active, !data.hitboxes.isEmpty else { return nil }
        let i = min(frame - data.startup, data.hitboxes.count - 1)
        return data.hitboxes[i].placed(at: origin, facing: facing)
    }

    /// Call once per frame. Returns victims that are hit for the FIRST time by this swing.
    mutating func collect(origin: (x: Double, y: Double), facing: Int,
                          targets: [(id: Int, box: Rect)]) -> [Int] {
        guard let hb = worldHitbox(origin: origin, facing: facing) else { return [] }
        var fresh: [Int] = []
        for t in targets where hb.overlaps(t.box) && !alreadyHit.contains(t.id) {
            alreadyHit.insert(t.id)
            fresh.append(t.id)
        }
        return fresh
    }
}

/// Turns variable frame times into whole fixed 60 Hz game frames.
struct FixedStepper {
    let step = 1.0 / 60
    private var accumulator = 0.0
    mutating func advance(dt: Double) -> Int {
        accumulator += dt
        var n = 0
        while accumulator >= step - 1e-9 { accumulator -= step; n += 1 }
        return n
    }
}
