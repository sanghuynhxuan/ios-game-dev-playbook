import Foundation

func dbToLinear(_ db: Double) -> Double { pow(10, db / 20) }
func linearToDb(_ x: Double) -> Double { 20 * log10(max(x, 1e-9)) }

/// A mixer bus: gain in dB, optional mute, optional parent. Effective gain multiplies up the chain.
final class Bus {
    let name: String
    var gainDb: Double
    var muted = false
    let parent: Bus?
    init(_ name: String, gainDb: Double = 0, parent: Bus? = nil) { self.name = name; self.gainDb = gainDb; self.parent = parent }
    var linear: Double { muted ? 0 : dbToLinear(gainDb) * (parent?.linear ?? 1) }
    var effectiveDb: Double { linearToDb(linear) }
}

/// Sidechain ducker. Feed it the voice signal; it returns the gain (linear) to apply to music.
struct Ducker {
    var sampleRate: Double
    var thresholdDb = -34.0       // voice detector above this means "speaking"
    var duckDb = -12.0            // how far music drops
    var attackMs = 60.0           // time constant going down (fast, so the first word is clear)
    var releaseMs = 500.0         // time constant coming back (slow, so it does not pump)
    var holdMs = 150.0            // keep ducked through short pauses between words
    private var detector = 0.0, holdLeft = 0.0, gainDb = 0.0
    init(sampleRate: Double) { self.sampleRate = sampleRate }

    private func coef(_ ms: Double) -> Double { exp(-1 / (sampleRate * ms / 1000)) }

    mutating func process(sidechain v: Double) -> Double {
        detector = max(abs(v), detector * coef(30))                       // peak detector, 30 ms decay
        if linearToDb(detector) > thresholdDb { holdLeft = holdMs / 1000 * sampleRate } else if holdLeft > 0 { holdLeft -= 1 }
        let target = holdLeft > 0 ? duckDb : 0.0
        let c = target < gainDb ? coef(attackMs) : coef(releaseMs)       // moving down uses attack, up uses release
        gainDb = c * gainDb + (1 - c) * target
        return dbToLinear(gainDb)
    }
    var currentDb: Double { gainDb }
}

/// Peak limiter, no lookahead: the gain drops instantly to keep the ceiling, then recovers slowly.
struct Limiter {
    var sampleRate: Double
    var ceilingDb = -1.0
    var releaseMs = 120.0
    private var gain = 1.0
    init(sampleRate: Double) { self.sampleRate = sampleRate }
    mutating func process(_ x: Double) -> Double {
        let ceiling = dbToLinear(ceilingDb)
        let needed = abs(x) > ceiling ? ceiling / abs(x) : 1.0
        let r = exp(-1 / (sampleRate * releaseMs / 1000))
        let recovering = gain * r + (1 - r) * 1.0
        gain = min(needed, recovering)
        return x * gain
    }
    var currentGain: Double { gain }
}
