import Foundation

/// A damped spring on one number, `amount`: 0 = rest shape, +0.3 = 30% longer along the axis, -0.3 = squashed.
/// The visible scale is volume (area in 2D) preserving: along = 1 + amount, across = 1 / along.
struct SquashSpring {
    var amount = 0.0
    var velocity = 0.0
    var stiffness = 400.0        // k: spring constant, omega = sqrt(k) rad/s (400 -> 20 rad/s, period 0.31 s)
    var dampingRatio = 0.35      // zeta: 0 = ring forever, 1 = no overshoot
    var minAmount = -0.5         // never flatter than 50% height
    var maxAmount = 0.6          // never longer than 160%

    var scaleAlong: Double { 1 + amount }
    var scaleAcross: Double { 1 / (1 + amount) }

    /// Sets the shape instantly (an impact) and kills the old motion.
    mutating func snap(to a: Double) {
        amount = min(max(a, minAmount), maxAmount)
        velocity = 0
    }

    /// Adds velocity to the spring (a soft nudge: a landing wobble, a button press).
    mutating func kick(_ v: Double) { velocity += v }

    /// Spring toward `target` (0 for rest, or the velocity stretch). Fixed substeps keep it stable at any dt.
    mutating func step(dt: Double, target: Double = 0) {
        let sub = 1.0 / 240
        let n = max(1, Int((dt / sub).rounded(.up)))
        let h = dt / Double(n)
        let c = 2 * dampingRatio * stiffness.squareRoot()
        for _ in 0..<n {
            let a = -stiffness * (amount - target) - c * velocity
            velocity += a * h
            amount += velocity * h
            if amount < minAmount { amount = minAmount; velocity = max(velocity, 0) }
            if amount > maxAmount { amount = maxAmount; velocity = min(velocity, 0) }
        }
    }
}

/// Stretch target while moving: 0 at rest, `maxStretch` at `maxSpeed` and above.
func stretchTarget(speed: Double, maxSpeed: Double, maxStretch: Double = 0.35) -> Double {
    maxStretch * min(max(speed / maxSpeed, 0), 1)
}

/// Squash size on impact: scales with impact speed, capped at `maxSquash`.
func impactSquash(speed: Double, refSpeed: Double, maxSquash: Double = 0.45) -> Double {
    -maxSquash * min(max(speed / refSpeed, 0), 1)
}
