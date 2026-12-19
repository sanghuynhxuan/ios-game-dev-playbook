import Foundation

// Flash never exceeds the ceiling, even with 10 stacked hits.
let stacked = FxTimeline(beats: (0..<10).map { Beat(t: 0.01 * Double($0), kind: .flash(amount: 0.5)) }, duration: 1)
for i in 0..<100 { precondition(stacked.flash(at: Double(i) * 0.01) <= 0.15 + 1e-9) }

// Hit stop freezes entity time for exactly 110 ms.
let before = heavyHit.entityClock(at: 0.25), after = heavyHit.entityClock(at: 0.50)
precondition(abs((after - before) - (0.25 - 0.110)) < 1e-9, "entities must lose 110 ms")

// Shake decays and is deterministic when scrubbed.
let a = heavyHit.shake(at: 0.3), b = heavyHit.shake(at: 0.3)
precondition(a.x == b.x && a.y == b.y)
precondition(abs(heavyHit.shake(at: 1.2).x) < abs(heavyHit.shake(at: 0.26).x) + 0.001)

// Same seed, same particle.
precondition(FxTimeline.hash(42) == FxTimeline.hash(42) && FxTimeline.hash(1) != FxTimeline.hash(2))
print("FxTimeline: all checks PASS")
