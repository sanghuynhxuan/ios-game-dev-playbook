import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

// A sweeping slash: the box grows forward over its 3 active frames.
let slash = AttackData(
    name: "slash", startup: 5, active: 3, recovery: 10,
    hitboxes: [Rect(x: 0.5, y: 0.2, w: 0.6, h: 0.5), Rect(x: 0.6, y: 0.1, w: 0.9, h: 0.7), Rect(x: 0.7, y: 0.0, w: 1.1, h: 0.9)],
    damage: 10, hitstun: 14)

// 1. frame data
check(slash.totalFrames == 18, "total frames = startup + active + recovery = 18")
var a = AttackInstance(slash)
var phases: [Phase] = []
for _ in 0..<19 { phases.append(a.phase); a.tick() }
check(phases[4] == .startup && phases[5] == .active && phases[7] == .active && phases[8] == .recovery && phases[17] == .recovery && phases[18] == .done,
      "phase boundaries at frames 5, 8 and 18")

// 2. no hitbox outside the active frames
var b = AttackInstance(slash)
var boxFrames: [Int] = []
for f in 0..<18 { if b.worldHitbox(origin: (0, 0), facing: 1) != nil { boxFrames.append(f) }; b.tick() }
check(boxFrames == [5, 6, 7], "a hitbox exists on frames 5, 6 and 7 only")

// 3. overlap semantics
let r = Rect(x: 0, y: 0, w: 1, h: 1)
check(r.overlaps(Rect(x: 0.5, y: 0.5, w: 1, h: 1)) && r.overlaps(Rect(x: 0.25, y: 0.25, w: 0.5, h: 0.5)), "overlapping and contained boxes hit")
check(!r.overlaps(Rect(x: 1, y: 0, w: 1, h: 1)) && !r.overlaps(Rect(x: 2, y: 2, w: 1, h: 1)), "touching edges and distant boxes do not hit")

// 4. one hit per swing per target: the dummy is inside the box for several frames
let dummy = (id: 7, box: Rect(x: 1.3, y: 0.0, w: 0.4, h: 1.0))
var s = AttackInstance(slash)
var hitFrames: [Int] = []
for f in 0..<18 {
    let fresh = s.collect(origin: (0, 0), facing: 1, targets: [dummy])
    if !fresh.isEmpty { hitFrames.append(f) }
    s.tick()
}
check(hitFrames == [6], "dummy is hit exactly once, on frame 6, even though the box still overlaps on frame 7")

// 5. the growing box misses at frame 5 (reach 1.1) and hits at 6 (reach 1.5)
var s5 = AttackInstance(slash)
for _ in 0..<5 { s5.tick() }
check(s5.collect(origin: (0, 0), facing: 1, targets: [dummy]).isEmpty, "frame 5 box (reach 1.1) misses the dummy at 1.3")

// 6. two targets in one swing are both hit once
let dummy2 = (id: 8, box: Rect(x: 1.35, y: 0.0, w: 0.3, h: 1.0))
var s6 = AttackInstance(slash)
var total: [Int] = []
for _ in 0..<18 { total += s6.collect(origin: (0, 0), facing: 1, targets: [dummy, dummy2]); s6.tick() }
check(Set(total) == [7, 8] && total.count == 2, "two targets are each hit once per swing")

// 7. facing left mirrors the box
let mirrored = slash.hitboxes[0].placed(at: (x: 10, y: 0), facing: -1)
check(abs(mirrored.x - (10 - 0.5 - 0.6)) < 1e-12 && abs(mirrored.w - 0.6) < 1e-12, "facing left mirrors the hitbox around the attacker")
let leftDummy = (id: 1, box: Rect(x: 8.3, y: 0, w: 0.4, h: 1))
var s7 = AttackInstance(slash)
for _ in 0..<6 { s7.tick() }
check(s7.collect(origin: (10, 0), facing: -1, targets: [leftDummy]) == [1], "a left-facing swing hits a target on its left")

// 8. a new swing can hit the same target again
var s8 = AttackInstance(slash)
for _ in 0..<6 { s8.tick() }
_ = s8.collect(origin: (0, 0), facing: 1, targets: [dummy])
var s9 = AttackInstance(slash)
for _ in 0..<6 { s9.tick() }
check(s9.collect(origin: (0, 0), facing: 1, targets: [dummy]) == [7], "a fresh swing is a fresh hit list")

// 9. frame advantage: hit stun 14, recovery 10
check(slash.advantageOnHit(activeIndex: 2) == 4 && slash.advantageOnHit(activeIndex: 0) == 2, "advantage on hit: +4 on the last active frame, +2 on the first")
var heavy = slash; heavy.recovery = 30
check(heavy.advantageOnHit(activeIndex: 2) < 0, "a move with long recovery is minus on hit (punishable)")

// 10. fixed stepper
var st = FixedStepper()
var frames = 0
for _ in 0..<144 { frames += st.advance(dt: 1.0 / 144) }   // one second at 144 Hz
check(abs(frames - 60) <= 1, "one second of 144 Hz frames yields 60 game frames")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
