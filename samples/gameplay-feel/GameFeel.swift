// Small, dependency-free building blocks for "feel". Original code, MIT.
import Foundation
// Every type takes dt explicitly so it can be tested without a window.

/// Fixed timestep accumulator: simulate at 1/hz, render whenever. Clamps long frames
/// (debugger pause, app resume) so the sim never "spirals" trying to catch up.
struct FixedStepper {
    let step: Double; var acc = 0.0; let maxSteps: Int
    init(hz: Double, maxSteps: Int = 5) { step = 1 / hz; self.maxSteps = maxSteps }
    /// Returns how many fixed steps to run, and alpha (0..1) for render interpolation.
    mutating func advance(_ frameDt: Double) -> (steps: Int, alpha: Double) {
        acc += min(frameDt, step * Double(maxSteps))
        var n = 0
        while acc >= step { acc -= step; n += 1 }
        return (n, acc / step)
    }
}

/// Coyote time: you may still jump a short moment after leaving a ledge.
struct Coyote {
    var window = 0.1; private var since = 99.0
    mutating func update(dt: Double, grounded: Bool) { since = grounded ? 0 : since + dt }
    mutating func consumeJump() -> Bool { if since <= window { since = 99; return true }; return false }
}

/// Input buffer: a press slightly BEFORE it is legal still fires when it becomes legal.
struct InputBuffer {
    var window = 0.12; private var age = 99.0
    mutating func press() { age = 0 }
    mutating func update(dt: Double) { age += dt }
    mutating func take() -> Bool { if age <= window { age = 99; return true }; return false }
}

/// Hit stop: each actor has its own clock scale; only the two involved actors freeze.
struct HitStop {
    private var left = 0.0
    mutating func trigger(light: Bool) { left = max(left, light ? 0.08 : 0.15) }
    /// Returns the dt this actor should simulate with (0 while frozen). Real time keeps counting.
    mutating func scaled(_ realDt: Double) -> Double {
        if left > 0 { left -= realDt; return 0 }
        return realDt
    }
    var frozen: Bool { left > 0 }
}

/// Trauma shake: offset = maxOffset * trauma^2 * noise. Squaring makes small hits subtle, big hits violent.
struct TraumaShake {
    var trauma = 0.0; var decayPerSecond = 1.4
    mutating func add(_ t: Double) { trauma = min(1, trauma + t) }
    mutating func update(dt: Double) { trauma = max(0, trauma - decayPerSecond * dt) }
    func offset(maxPixels: Double, noise: Double) -> Double { maxPixels * trauma * trauma * noise }
}

/// Exponential smoothing that is independent of frame rate (use for cameras, UI lerps).
func smooth(current: Double, target: Double, halfLife: Double, dt: Double) -> Double {
    target + (current - target) * pow(0.5, dt / halfLife)
}

/// Ease-out back: overshoots then settles. Good for pop-in of UI and reward icons.
func easeOutBack(_ t: Double) -> Double { let c1 = 1.70158, c3 = c1 + 1; let x = t - 1; return 1 + c3 * x * x * x + c1 * x * x }
