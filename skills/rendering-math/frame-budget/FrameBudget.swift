import Foundation

func budgetMs(fps: Float) -> Float { 1000 / fps }

/// Fixed capacity ring of recent frame times in milliseconds.
struct FrameRecorder {
    private var buf: [Float]
    private var next = 0
    private(set) var count = 0
    init(capacity: Int) { buf = Array(repeating: 0, count: capacity) }

    mutating func record(_ ms: Float) {
        buf[next] = ms
        next = (next + 1) % buf.count
        count = min(count + 1, buf.count)
    }
    private var values: [Float] { Array(buf[0..<count]).sorted() }

    /// Nearest-rank percentile, p in 0...100.
    func percentile(_ p: Float) -> Float {
        let v = values
        guard !v.isEmpty else { return 0 }
        let rank = max(1, Int((p / 100 * Float(v.count)).rounded(.up)))
        return v[min(rank, v.count) - 1]
    }
    var mean: Float { count == 0 ? 0 : values.reduce(0, +) / Float(count) }
    func missed(budget: Float) -> Int { values.filter { $0 > budget }.count }
    /// A hitch is a frame longer than `factor` times the median.
    func hitches(factor: Float = 2) -> Int { let m = percentile(50); return values.filter { $0 > m * factor }.count }
}

/// CPU and GPU work on different frames when pipelined (triple buffering): the slower side sets the pace.
func pipelinedFrameMs(cpu: Float, gpu: Float) -> Float { max(cpu, gpu) }
func serialFrameMs(cpu: Float, gpu: Float) -> Float { cpu + gpu }

/// Display refresh locks the delivered frame time to multiples of the refresh interval (no VRR).
func presentedMs(workMs: Float, refreshHz: Float) -> Float {
    let interval = 1000 / refreshHz
    return (workMs / interval).rounded(.up) * interval
}

/// First order thermal model (all constants are GUESSES, fit them from a real 10 minute run).
/// dT/dt = (power * resistance - (T - ambient)) / tau. Above `throttleStart` the clock scale falls linearly to `minScale` at `throttleEnd`.
struct ThermalModel {
    var ambient: Float = 25, temp: Float = 25
    var resistance: Float = 12        // degrees C per watt at equilibrium
    var tau: Float = 120              // seconds
    var throttleStart: Float = 38, throttleEnd: Float = 46, minScale: Float = 0.5
    var scale: Float { temp <= throttleStart ? 1 : max(minScale, 1 - (1 - minScale) * (temp - throttleStart) / (throttleEnd - throttleStart)) }

    /// `watts` is the power at full clock; actual power is watts * scale.
    mutating func step(dt: Float, watts: Float) {
        let p = watts * scale
        temp += dt * (p * resistance - (temp - ambient)) / tau
    }
}
