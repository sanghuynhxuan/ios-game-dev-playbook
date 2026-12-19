import Foundation

/// A dozen-plus easing curves. Every curve maps t in 0...1 to progress; input is clamped.
/// Overshooting curves (back, elastic, spring) go outside 0...1 on purpose.
enum Ease: CaseIterable {
    case linear
    case quadIn, quadOut, quadInOut
    case cubicIn, cubicOut, cubicInOut
    case sineInOut, expoOut, circOut
    case backIn, backOut, backInOut
    case elasticOut, bounceOut, springOut

    func callAsFunction(_ x: Double) -> Double { ease(self, x) }
}

private let c1 = 1.70158          // classic "back" overshoot constant (about 10% overshoot)
private let c2 = c1 * 1.525
private let c3 = c1 + 1

func ease(_ e: Ease, _ x: Double) -> Double {
    let t = min(max(x, 0), 1)
    switch e {
    case .linear: return t
    case .quadIn: return t * t
    case .quadOut: return 1 - (1 - t) * (1 - t)
    case .quadInOut: return t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
    case .cubicIn: return t * t * t
    case .cubicOut: return 1 - pow(1 - t, 3)
    case .cubicInOut: return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    case .sineInOut: return -(cos(Double.pi * t) - 1) / 2
    case .expoOut: return t == 1 ? 1 : 1 - pow(2, -10 * t)
    case .circOut: return (1 - pow(t - 1, 2)).squareRoot()
    case .backIn: return c3 * t * t * t - c1 * t * t
    case .backOut: return 1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2)
    case .backInOut:
        return t < 0.5 ? (pow(2 * t, 2) * ((c2 + 1) * 2 * t - c2)) / 2
                       : (pow(2 * t - 2, 2) * ((c2 + 1) * (t * 2 - 2) + c2) + 2) / 2
    case .elasticOut:
        if t == 0 || t == 1 { return t }
        return pow(2, -10 * t) * sin((t * 10 - 0.75) * (2 * Double.pi / 3)) + 1
    case .bounceOut:
        let n1 = 7.5625, d1 = 2.75
        if t < 1 / d1 { return n1 * t * t }
        if t < 2 / d1 { let u = t - 1.5 / d1; return n1 * u * u + 0.75 }
        if t < 2.5 / d1 { let u = t - 2.25 / d1; return n1 * u * u + 0.9375 }
        let u = t - 2.625 / d1; return n1 * u * u + 0.984375
    case .springOut:
        // damped cosine: starts at 0, overshoots, rings 1.5 times, ends at about 1.0025
        return 1 - exp(-6 * t) * cos(2 * Double.pi * 1.5 * t)
    }
}

extension Ease {
    var name: String { "\(self)" }
    /// Mirror: easeOut(t) = 1 - easeIn(1 - t).
    static func mirrored(_ f: (Double) -> Double, _ t: Double) -> Double { 1 - f(1 - t) }
}
