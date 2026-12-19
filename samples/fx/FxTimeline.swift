// A seekable effect timeline: one move = fixed list of beats, driven by a time value you can
// scrub. Because time is an input (not a side effect) you can render frame N of an effect in a
// test, dump a contact sheet, and compare effects side by side.
// Test: swiftc FxTimeline.swift main.swift -o fx && ./fx
import Foundation

struct Beat { let t: Double; let kind: Kind
    enum Kind { case anticipation, impact(radius: Double), shake(amount: Double), hitStop(ms: Double),
                     flash(amount: Double), afterglow } }

struct FxTimeline {
    let beats: [Beat]
    let duration: Double

    /// Screen flash: add AFTER nothing, then clamp. Stacked big hits must not strobe.
    func flash(at t: Double) -> Double {
        var f = 0.0
        for b in beats { if case .flash(let a) = b.kind, t >= b.t {
            f = max(f, a * exp(-(t - b.t) * 14)) } }       // max, not +=, and decays fast
        return min(f, 0.15)                                  // ceiling: photosensitivity + dark scenes
    }
    /// Camera shake: amplitude decays fast; offset is deterministic so a screenshot is repeatable.
    func shake(at t: Double) -> (x: Double, y: Double) {
        var a = 0.0
        for b in beats { if case .shake(let amt) = b.kind, t >= b.t { a += amt * exp(-(t - b.t) * 9) } }
        return (sin(t * 71) * a, cos(t * 53) * a)
    }
    /// Time dilation for hit stop: attacker and target freeze, particles/sound keep running.
    func entityClock(at t: Double) -> Double {
        var frozen = 0.0
        for b in beats { if case .hitStop(let ms) = b.kind, t > b.t { frozen += min(ms / 1000, t - b.t) } }
        return t - frozen
    }
    /// Seed-stable random so the same effect replays identically when scrubbed.
    static func hash(_ n: Int) -> Double {
        var x = UInt32(truncatingIfNeeded: n) &* 747796405 &+ 2891336453
        x = ((x >> ((x >> 28) &+ 4)) ^ x) &* 277803737
        return Double((x >> 22) ^ x) / Double(UInt32.max)
    }
}

/// Example: a heavy sword hit. Three beats: warn, hit, afterglow.
let heavyHit = FxTimeline(beats: [
    Beat(t: 0.00, kind: .anticipation),
    Beat(t: 0.25, kind: .hitStop(ms: 110)),
    Beat(t: 0.25, kind: .impact(radius: 2.4)),
    Beat(t: 0.25, kind: .flash(amount: 0.12)),
    Beat(t: 0.25, kind: .shake(amount: 0.06)),
    Beat(t: 0.60, kind: .afterglow)], duration: 1.4)
