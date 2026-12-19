import Foundation

/// Fraction of the screen height covered by a sphere of `radius` at `distance` seen with vertical fov `fovY`.
/// 1.0 means the object's diameter is as tall as the screen.
func screenFraction(radius: Float, distance: Float, fovY: Float) -> Float {
    let visibleHeight = 2 * distance * tanf(fovY * 0.5)
    return (2 * radius) / max(visibleHeight, 1e-6)
}

/// Picks a LOD index (0 = most detailed) from the screen fraction, with hysteresis.
/// thresholds[i] is the screen fraction below which we leave LOD i for LOD i+1 (descending list).
/// `hysteresis` is a relative band: we only go back to a better LOD after the size is
/// thresholds[i] * (1 + hysteresis) or more.
struct LodSelector {
    var thresholds: [Float]
    var hysteresis: Float
    private(set) var current = 0

    init(thresholds: [Float], hysteresis: Float, start: Int = 0) {
        self.thresholds = thresholds
        self.hysteresis = hysteresis
        self.current = start
    }

    mutating func update(screenFraction s: Float) -> Int {
        // go coarser while below the exit threshold of the current level
        while current < thresholds.count && s < thresholds[current] { current += 1 }
        // go finer while above the (raised) entry threshold of the level above
        while current > 0 && s >= thresholds[current - 1] * (1 + hysteresis) { current -= 1 }
        return current
    }
}

/// Distance based version with the same hysteresis idea. distances ascending: LOD i is used below distances[i].
struct DistanceLod {
    var distances: [Float]
    var hysteresis: Float
    private(set) var current = 0

    mutating func update(distance d: Float) -> Int {
        while current < distances.count && d >= distances[current] * (1 + hysteresis) { current += 1 }
        while current > 0 && d < distances[current - 1] { current -= 1 }
        return current
    }
}

/// Cross fade weight for a transition band [start, end] in screen fraction (1 = old level fully visible).
func crossFade(_ s: Float, start: Float, end: Float) -> Float {
    min(1, max(0, (s - end) / (start - end)))
}
